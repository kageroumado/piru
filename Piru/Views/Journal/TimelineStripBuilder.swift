import SwiftData
import SwiftUI

/// Builds the global time map once, then lays out day slices on demand
/// (newest first) so the model can publish them progressively.
@MainActor
struct TimelineStripBuilder {
    private let colorMap: [String: Color]
    private let remainingFractions: [PersistentIdentifier: Double]
    private let style: TimelineDayLayout.Style
    private var pkCurves: Bool {
        style.pkMode
    }

    /// Effect states per substance (lowercased canonical name) — the same
    /// acute-effect curves every other timeline surface draws. Doses without
    /// duration data have no state and appear as dots/cards only, exactly as
    /// they render as markers elsewhere.
    private let statesBySubstance: [String: [ActiveSubstanceState]]
    /// Resolved once per log, rather than rebuilding a clearance pool per chart pixel.
    private let zeroOrderDisplayCurvesBySubstance: [String: ZeroOrderDisplayCurve]
    /// Every state in ``statesBySubstance``, by dose time: a slice's
    /// milestones and the live edge's word read the few states near them by
    /// binary search, never the whole log per slice.
    private let statesByTime: [ActiveSubstanceState]
    /// The longest effect window (``milestoneWindow(_:)``) among
    /// ``statesByTime``, in seconds: a state ending inside a range started at
    /// most this long before it.
    private let longestWindowSeconds: TimeInterval
    /// Effect mode under a relative ``TimelineCurveScale``: per substance, each
    /// state's weight divided by its reference crest, parallel to
    /// ``statesBySubstance``. Empty under ``TimelineCurveScale/doseStrength``,
    /// where the curve reads ``ActiveSubstanceState/doseIntensity`` as is.
    private let relativeWeightsBySubstance: [String: [Double]]
    /// Effect mode: per substance, the weight each state's curve is drawn
    /// with, parallel to ``statesBySubstance`` — the scale's weight divided by
    /// its ``stackDivisors(states:weights:ends:)`` divisor, so a stack of doses
    /// keeps its shape at the lane's edge instead of being clipped flat there.
    private let effectWeightsBySubstance: [String: [Double]]
    /// Effect mode: per substance, the minutes after each dose its curve is
    /// drawn to (``visibleDrawMinutes(for:weight:drawEnd:)``), parallel to
    /// ``statesBySubstance``.
    private let curveEndsBySubstance: [String: [Double]]
    /// Raw entries per substance (lowercased name, ascending) — the PK mode's
    /// input.
    private let entriesBySubstance: [String: [DoseEntry]]
    /// PK mode's per-dose weight: the amount, read in the unit most of its
    /// substance's doses share so 500 mg and 1 g stack as 500 and 1 000. A dose
    /// with no amount, or in a unit that can't be read in that one, weighs nothing.
    private let pkDoseWeights: [PersistentIdentifier: Double]
    /// One day of the strip: its groups (newest first) and its time range
    /// [bottomTime, topTime) on the strip.
    private struct Slice: Equatable {
        let date: Date
        let isToday: Bool
        let topTime: Date
        let bottomTime: Date
        let groups: [TimelineDayLayout.CardGroup]
        /// Whole days are skipped between this slice's top and the next
        /// newer one: the strip breaks above it.
        let breakAbove: Bool
        /// The next older slice starts after a break: the axis fades out at
        /// this slice's bottom.
        let breakBelow: Bool
    }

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

    /// Heart-rate samples across the strip's recent stretch, ascending. Empty
    /// when the health overlay is off or nothing was recorded.
    private let heartRate: [HeartRateSample]

    /// Per-day slices, newest first.
    private let slices: [Slice]
    private let map: TimelineTimeMap
    /// Each curve's color, by its states' canonical name.
    private let curveColors: [String: Color]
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

    /// PK mode: per-substance all-time peak concentration — the
    /// normalization scale that keeps a substance's curve continuous across
    /// slice boundaries.
    private var peakCache: [String: Double] = [:]
    /// PK mode: per-substance resolved rate constants, cached across slices.
    private var pkConstantsCache: [String: TimelineActivity.PKConstants?] = [:]
    /// PK mode: per-substance resolved library row, cached across slices.
    private var pkSubstanceCache: [String: Substance?] = [:]
    /// PK mode: per-entry resolved kinetics (product release, depot, meal, duration), cached across slices.
    private var pkKineticsCache: [PersistentIdentifier: DoseKinetics?] = [:]
    /// Effect mode: per substance, its longest drawn curve in minutes, so a
    /// slice finds the states that reach it by bisection.
    private var longestCurveEndCache: [String: Double] = [:]
    /// PK mode: per substance, its doses' timestamps in order and the longest
    /// six-half-life tail among them, so a slice finds the doses that reach it
    /// by bisection.
    private var pkReachCache: [String: (timestamps: [Date], longestTailMinutes: Double)] = [:]

    var sliceCount: Int {
        slices.count
    }

    // MARK: Curve tables

    /// The log's curve tables: what every slice's curves, milestones and
    /// compression read, with the doses they were made from. ``curves(entries:colors:colorMap:style:curveScale:sessions:resolved:hiddenCurveSubstances:)``
    /// makes them in one step of the main actor and ``init(curves:colorMap:zoom:compressGaps:heartRate:)``
    /// cuts the slices and the time map from them in another, so a caller
    /// building a long log can yield between the two.
    struct Curves {
        /// The doses with a finite timestamp, in the caller's order.
        fileprivate let entries: [DoseEntry]
        fileprivate var resolved: Resolved
        fileprivate let style: TimelineDayLayout.Style
        fileprivate let statesBySubstance: [String: [ActiveSubstanceState]]
        fileprivate let zeroOrderDisplayCurvesBySubstance: [String: ZeroOrderDisplayCurve]
        fileprivate let statesByTime: [ActiveSubstanceState]
        fileprivate let longestWindowSeconds: TimeInterval
        fileprivate let relativeWeightsBySubstance: [String: [Double]]
        fileprivate let effectWeightsBySubstance: [String: [Double]]
        fileprivate let curveEndsBySubstance: [String: [Double]]
        /// The states whose spans may hold the axis open.
        fileprivate let protectingStates: [ActiveSubstanceState]
        /// The doses body-load mode draws: every dose but those of a substance
        /// hidden from timelines.
        fileprivate let pkEntries: [DoseEntry]
        fileprivate let entriesBySubstance: [String: [DoseEntry]]
        fileprivate let pkDoseWeights: [PersistentIdentifier: Double]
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
        let grouped = Dictionary(grouping: states) { Self.seriesKey(for: $0) }
            .mapValues { $0.sorted { $0.doseTimestamp < $1.doseTimestamp } }
        let zeroOrderCourses = grouped.compactMapValues { TimelineCurveModel.zeroOrderCourse(for: $0) }
        let relative: [String: [Double]] = if let lookback = curveScale.lookback, !style.pkMode {
            grouped.compactMapValues { substanceStates in
                substanceStates.allSatisfy(\.isShapeOnly) ? nil : Self.relativeWeights(states: substanceStates, lookback: lookback)
            }
        } else {
            [:]
        }
        let curveEnds = Dictionary(uniqueKeysWithValues: grouped.map { key, states in
            var ends = states.map(Self.drawMinutes(for:))
            if let end = zeroOrderCourses[key]?.circulationEnd, let last = states.last {
                ends[ends.count - 1] = max(ends[ends.count - 1], end.timeIntervalSince(last.doseTimestamp) / 60)
            }
            return (key, ends)
        })
        let effectWeights: [String: [Double]] = style.pkMode ? [:] : Dictionary(uniqueKeysWithValues: grouped.map { key, substanceStates in
            let base = relative[key] ?? substanceStates.map(\.doseIntensity)
            if zeroOrderCourses[key] != nil { return (key, relative[key] ?? substanceStates.map(\.doseMagnitude)) }
            let ends = curveEnds[key] ?? substanceStates.map(Self.drawMinutes(for:))
            let divisors = Self.stackDivisors(states: substanceStates, weights: base, ends: ends)
            return (key, zip(base, divisors).map { $0 / $1 })
        })
        let zeroOrderDisplayCurves = Dictionary(uniqueKeysWithValues: zeroOrderCourses.map { key, course in
            let weights = effectWeights[key] ?? grouped[key, default: []].map(\.doseMagnitude)
            return (key, ZeroOrderDisplayCurve(course: course, weights: weights))
        })
        let drawnEnds: [String: [Double]] = Dictionary(uniqueKeysWithValues: grouped.map { key, substanceStates in
            let ends = curveEnds[key] ?? substanceStates.map(Self.drawMinutes(for:))
            if zeroOrderCourses[key] != nil { return (key, ends) }
            guard let weights = effectWeights[key] else { return (key, ends) }
            return (key, substanceStates.indices.map { i in
                Self.visibleDrawMinutes(for: substanceStates[i], weight: weights[i], drawEnd: ends[i])
            })
        })
        // Body-load mode's input; effect mode never reads it.
        let pkEntries = hiddenCurveSubstances.isEmpty ? entries : entries.filter { !hidesCurve($0.substance) }
        var bySubstance: [String: [DoseEntry]] = [:]
        if style.pkMode {
            bySubstance = Dictionary(grouping: pkEntries) { $0.substance.lowercased() }
            for k in bySubstance.keys {
                bySubstance[k]?.sort { $0.timestamp < $1.timestamp }
            }
        }
        var weights: [PersistentIdentifier: Double] = [:]
        if style.pkMode {
            for substanceEntries in bySubstance.values {
                let quantities = substanceEntries.map(\.quantity)
                guard let unitOf = DoseQuantity.reference(among: quantities.compactMap(\.self)) else { continue }
                for (entry, dose) in zip(substanceEntries, quantities) {
                    weights[entry.persistentModelID] = dose?.value(inUnitOf: unitOf)
                }
            }
        }

        let notes = resolved.sessions.values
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

        return Curves(
            entries: entries,
            resolved: resolved,
            style: style,
            statesBySubstance: grouped,
            zeroOrderDisplayCurvesBySubstance: zeroOrderDisplayCurves,
            statesByTime: states.sorted { $0.doseTimestamp < $1.doseTimestamp },
            longestWindowSeconds: states.map { Self.milestoneWindow($0).duration }.max() ?? 0,
            relativeWeightsBySubstance: relative,
            effectWeightsBySubstance: effectWeights,
            curveEndsBySubstance: drawnEnds,
            protectingStates: protectingStates,
            pkEntries: pkEntries,
            entriesBySubstance: bySubstance,
            pkDoseWeights: weights,
            notes: notes,
            newestDose: newestDose,
        )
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
        self.now = now
        self.colorMap = colorMap
        let style = curves.style
        self.style = style
        self.heartRate = heartRate.sorted { $0.date < $1.date }
        remainingFractions = curves.resolved.remainingFractions
        statesBySubstance = curves.statesBySubstance
        zeroOrderDisplayCurvesBySubstance = curves.zeroOrderDisplayCurvesBySubstance
        statesByTime = curves.statesByTime
        longestWindowSeconds = curves.longestWindowSeconds
        relativeWeightsBySubstance = curves.relativeWeightsBySubstance
        effectWeightsBySubstance = curves.effectWeightsBySubstance
        curveEndsBySubstance = curves.curveEndsBySubstance
        entriesBySubstance = curves.entriesBySubstance
        pkDoseWeights = curves.pkDoseWeights
        notes = curves.notes
        var curveColors: [String: Color] = [:]
        for state in curves.statesByTime where curveColors[state.canonicalName] == nil {
            curveColors[state.canonicalName] = SubstancePalette.color(for: state.canonicalName, colorMap: colorMap)
        }
        self.curveColors = curveColors
        let entries = curves.entries
        let resolved = curves.resolved
        let pkEntries = curves.pkEntries

        // Slices are journal days (`Calendar.journalDay`): keyed by the date a
        // day is named after, spanning from its Day Starts At hour to the next.
        let calendar = Calendar.current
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
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let byDay = Dictionary(grouping: entries) {
            resolved.days[$0.persistentModelID] ?? calendar.journalDay(for: $0.timestamp, boundaryHour: boundaryHour)
        }
        // Today always gets a slice, dosed or not: the live edge lies in it,
        // and a slice tagged with the last dosed day would otherwise run past
        // the day's start and call this morning "Yesterday".
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let dayStart = { (day: Date) in calendar.journalDayStart(of: day, boundaryHour: boundaryHour) }
        var dayDates = Set(byDay.keys).union([today]).sorted(by: >)
        guard let oldestDay = byDay.keys.min() else { return nil }

        // Strip bounds: from just before the oldest dose up past "now" to
        // where the longest still-running curve ends plus a margin, capped at
        // half a day so a multi-day half-life can't make the future a
        // screen-tall empty run. The curve mode decides what "running" means:
        // an effect curve until it narrows to a sliver of the lane
        // (``liveEdgeMinutes(for:weight:drawEnd:)``), or six half-lives in
        // body-load mode.
        let globalStart = byDay[oldestDay]!.map(\.timestamp).min()!.addingTimeInterval(-5 * 60)
        let currentTime = now
        let modeledCurves: [DateInterval] = style.pkMode
            ? TimelineActivity.pkActivityIntervals(entries: pkEntries)
            : curves.statesBySubstance.flatMap { key, substanceStates in
                let ends = curves.curveEndsBySubstance[key] ?? []
                let weights = curves.effectWeightsBySubstance[key]
                return zip(substanceStates.indices, ends).map { index, end in
                    let state = substanceStates[index]
                    let held = weights.map { Self.liveEdgeMinutes(for: state, weight: $0[index], drawEnd: end) } ?? end
                    return DateInterval(start: state.doseTimestamp, duration: max(0, held * 60))
                }
            }
        let globalEnd = Self.stripEnd(
            now: currentTime,
            modeledCurves: modeledCurves,
            newestDose: curves.newestDose,
        )
        // Hours past today's end belong to tomorrow's slice, so they sit under
        // its own tag rather than above Now under "Today".
        let tomorrow = calendar.journalDay(after: today)
        if globalEnd > dayStart(tomorrow), !dayDates.contains(tomorrow) {
            dayDates = (dayDates + [tomorrow]).sorted(by: >)
        }

        // Where each curve is still above threshold and not yet a baseline —
        // the spans compression must leave at the uniform scale.
        let activeIntervals = TimelineActivity.protectingIntervals(
            style.pkMode
                ? TimelineActivity.pkActiveSpans(entries: pkEntries.filter { !$0.isBackgroundMed })
                : TimelineActivity.activeSpans(states: curves.protectingStates),
        )
        let activeByDay: [Date: Date] = Dictionary(
            activeIntervals.map { (calendar.journalDay(for: $0.start, boundaryHour: boundaryHour), $0.end) },
            uniquingKeysWith: { Swift.max($0, $1) },
        )

        // Slices, newest first. A slice runs from its day's start up to the
        // next newer dosed day's start; when whole days lie between the two
        // and compression is on, the slice instead ends where its day's
        // activity ends (its day's end at the earliest) and the skipped days
        // become a break. The newest slice runs to the strip's live edge.
        var sliceInfos: [Slice] = []
        let cardHeight = TimelineDoseBubble.height(for: style.bubbleStyle)
        var activeUntil = Date.distantPast
        for index in dayDates.indices.reversed() {
            let day = dayDates[index]
            activeUntil = max(activeUntil, activeByDay[day] ?? .distantPast)
            let nextDay = calendar.journalDay(after: day)
            // Newest first, so the next newer day is the one before.
            let newerDay = index > 0 ? dayDates[index - 1] : nil
            var topTime = newerDay.map(dayStart) ?? globalEnd
            var breakAbove = false
            if compressGaps, let newerDay, newerDay > nextDay {
                let activityEnd = max(dayStart(nextDay), activeUntil.addingTimeInterval(Self.futureMarginSeconds))
                if activityEnd < dayStart(newerDay) {
                    topTime = activityEnd
                    breakAbove = true
                }
            }
            let bottomTime = day == oldestDay ? globalStart : dayStart(day)
            let groups = Self.makeGroups(
                dayEntries: byDay[day] ?? [],
                resolved: resolved,
                cardHeight: cardHeight,
            )
            sliceInfos.append(Slice(
                date: day,
                isToday: day == today,
                topTime: topTime,
                bottomTime: bottomTime,
                groups: groups,
                breakAbove: breakAbove,
                breakBelow: sliceInfos.last?.breakAbove ?? false,
            ))
        }
        sliceInfos.reverse()
        slices = sliceInfos

        // Global map: uniform points-per-minute, with dead time capped
        // (unless compression is off) and every curve's active span left at
        // the uniform scale. Every slice boundary, group anchor, curve edge,
        // and "now" is a breakpoint.
        let ppm = TimelineDayLayout.basePointsPerMinute * CGFloat(TimelineZoom.clamped(zoom))
        map = TimelineTimeMap(
            start: globalStart,
            end: globalEnd,
            now: currentTime,
            slices: sliceInfos.map { slice in
                TimelineTimeMap.Slice(
                    bottomTime: slice.bottomTime,
                    topTime: slice.topTime,
                    breakAbove: slice.breakAbove,
                    minimumHeight: Self.minimumSliceHeight(groups: slice.groups),
                )
            },
            anchors: sliceInfos.flatMap { $0.groups.map(\.representativeTime) },
            activeIntervals: activeIntervals,
            pointsPerMinute: ppm,
            compressGaps: compressGaps,
        )
    }

    /// The strip's live edge: past now by at least ``minimumFutureSeconds``,
    /// out to the last still-running curve's end plus ``futureMarginSeconds``,
    /// and never short of the newest dose — a dose logged ahead of now is on
    /// the strip like any other, and the strip's oldest moment (five minutes
    /// before the oldest dose) always lies below its live edge.
    ///
    /// A curve reaches at most ``maximumFutureSeconds`` past the later of its
    /// dose and now: a dose already taken holds the edge half a day past now
    /// at most, and a dose logged days ahead still draws its whole curve.
    static func stripEnd(now: Date, modeledCurves: [DateInterval], newestDose: Date) -> Date {
        let curvesEnd = modeledCurves
            .filter { $0.end > now }
            .map { curve in
                min(
                    curve.end.addingTimeInterval(futureMarginSeconds),
                    max(curve.start, now).addingTimeInterval(maximumFutureSeconds),
                )
            }
            .max()
        return max(
            now.addingTimeInterval(minimumFutureSeconds),
            curvesEnd ?? .distantPast,
            newestDose.addingTimeInterval(minimumFutureSeconds),
        )
    }

    /// The strip always runs at least this far past now, so the live edge
    /// has room for its arrowhead and fade even when nothing is active.
    private static let minimumFutureSeconds: TimeInterval = 10 * 60
    /// Breathing room past the last curve's modeled end.
    private static let futureMarginSeconds: TimeInterval = 30 * 60
    /// Ceiling on how far past its dose (or now, for a dose already taken) a
    /// curve holds the live edge open, whatever is still active.
    private static let maximumFutureSeconds: TimeInterval = 12 * 3_600

    /// Room a slice's cards need so they never spill into the next day:
    /// every card stacked from under the day tag, with envelope padding
    /// counted for each group, down to ``sliceBottomMargin``.
    private static func minimumSliceHeight(groups: [TimelineDayLayout.CardGroup]) -> CGFloat {
        TimelineStripDayContent.reservedTop(breakAbove: 0) + TimelineGutterLabels.gap
            + groups.map(\.height).reduce(0, +)
            + CGFloat(max(0, groups.count - 1)) * TimelineDayLayout.groupGap
            + CGFloat(groups.count) * TimelineDayLayout.envelopePad * 2
            + TimelineDayLayout.envelopeFooterHeight + sliceBottomMargin
    }

    /// Clear space a session envelope keeps above the slice's bottom edge.
    private static let sliceBottomMargin: CGFloat = 12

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

        var groups = slice.groups

        // Session runs — consecutive groups sharing a session, with at least
        // two doses total, earn an envelope (single-dose sessions would just
        // duplicate the card's own tap target; the dose screen links onward).
        var runs: [(sessionID: UUID, range: ClosedRange<Int>)] = []
        var i = 0
        while i < groups.count {
            guard let sid = groups[i].sessionID else { i += 1; continue }
            var j = i
            while j + 1 < groups.count, groups[j + 1].sessionID == sid {
                j += 1
            }
            let doseCount = groups[i ... j].reduce(0) { $0 + $1.items.reduce(0) { $0 + $1.doseCount } }
            if doseCount >= 2 {
                runs.append((sid, i ... j))
                for k in i ... j {
                    groups[k].inSession = true
                }
            }
            i = j + 1
        }
        // Envelope padding, in axis direction: above the run's newest group
        // and pad+footer below its oldest. Groups are newest-first.
        var padAbove = [CGFloat](repeating: 0, count: groups.count)
        var padBelow = [CGFloat](repeating: 0, count: groups.count)
        for run in runs {
            padAbove[run.range.lowerBound] = TimelineDayLayout.envelopePad
            padBelow[run.range.upperBound] = TimelineDayLayout.envelopePad + TimelineDayLayout.envelopeFooterHeight
        }

        // Anchor each group's center at its time, then push down (into the
        // past) whatever collides — the connectors keep the true position
        // legible. The newest group also clears the day tag's row, so its
        // capsule never slides under the tag. A session run is fitted the
        // moment its oldest group lands, so the groups below it lay out
        // against the run's final position.
        let reservedTop = TimelineStripDayContent.reservedTop(breakAbove: breakAbove)
        func floorY(_ k: Int) -> CGFloat {
            k == 0
                ? padAbove[0] + reservedTop + TimelineGutterLabels.gap
                : groups[k - 1].bottomY + padBelow[k - 1] + TimelineDayLayout.groupGap + padAbove[k]
        }
        // With the axis off nothing is positioned in time, so no run needs
        // fitting.
        let lastCardBottomLimit = style.showsAxis
            ? mapHeight - Self.sliceBottomMargin - TimelineDayLayout.envelopePad - TimelineDayLayout.envelopeFooterHeight
            : .infinity
        var envelopes: [TimelineDayLayout.SessionEnvelope] = []
        for k in groups.indices {
            groups[k].timeY = localY(groups[k].representativeTime)
            groups[k].topY = max(groups[k].timeY - groups[k].height / 2, floorY(k))
            if let run = runs.first(where: { $0.range.upperBound == k }) {
                envelopes.append(Self.fitRun(
                    &groups,
                    sessionID: run.sessionID,
                    range: run.range,
                    floor: floorY(run.range.lowerBound),
                    limit: lastCardBottomLimit,
                ))
            }
        }

        let deepestBottom = max(
            groups.filter { !$0.inSession }.map(\.bottomY).max() ?? 0,
            envelopes.map(\.yEnd).max() ?? 0,
        )
        let totalHeight = max(mapHeight, deepestBottom + Self.sliceBottomMargin)

        // A hidden dose's connector runs to the "+n more" footer that stands
        // in for its bubble.
        let moreRowY: [UUID: CGFloat] = Dictionary(
            envelopes.filter { $0.hiddenDoseCount > 0 }
                .map { ($0.id, $0.yEnd - TimelineDayLayout.envelopeFooterHeight / 2) },
            uniquingKeysWith: { first, _ in first },
        )
        var doseDots: [TimelineDayLayout.DoseDot] = []
        var connectors: [TimelineDayLayout.Connector] = []
        for group in groups {
            for (itemIndex, item) in group.items.enumerated() {
                let dotY = localY(item.timestamp)
                let endY: CGFloat? = if let endTime = item.endTime, endTime > item.timestamp {
                    localY(min(endTime, slice.topTime))
                } else {
                    nil
                }
                doseDots.append(TimelineDayLayout.DoseDot(id: item.id, y: dotY, color: item.color, endY: endY))
                let cardCenterY: CGFloat = if itemIndex >= group.visibleItems.count, let sessionID = group.sessionID, let y = moreRowY[sessionID] {
                    y
                } else {
                    group.topY
                        + CGFloat(itemIndex) * (group.cardHeight + TimelineDayLayout.cardSpacing)
                        + group.cardHeight / 2
                }
                connectors.append(TimelineDayLayout.Connector(fromY: dotY, toY: cardCenterY, color: item.color))
            }
        }

        let showsLiveEdge = index == 0
        let nowY: CGFloat? = if now >= slice.bottomTime, now <= slice.topTime {
            localY(now)
        } else {
            nil
        }

        let labelCenters = TimelineGutterLabels.doseLabelCenters(doseYs: groups.map(\.timeY), nowY: nowY)
        for k in groups.indices {
            groups[k].showsTimeLabel = labelCenters[k] != nil
            groups[k].labelY = labelCenters[k] ?? groups[k].timeY
        }

        let sliceCompressedRuns = compressedRuns(slice: slice)
        let hourTicks = hourTicks(
            slice: slice,
            localY: localY,
            mapHeight: mapHeight,
            reservedTop: reservedTop,
            groups: groups,
            nowY: nowY,
            compressedRuns: sliceCompressedRuns,
        )

        // With the axis off nothing draws the curves, so skip sampling them.
        let series = style.showsAxis ? curveSeries(slice: slice, localY: localY) : []

        let capsuleYs = groups.filter(\.showsTimeLabel).map(\.labelY) + [nowY].compactMap(\.self)
        let noteMarks = sliceNotes(in: slice)
            .map { note in
                let y = localY(note.timestamp)
                let frame = TimelineGutterLabels.Frame(center: y, height: TimelineNoteLane.glyphSize)
                return TimelineDayLayout.NoteMark(
                    id: note.id,
                    sessionID: note.sessionID,
                    kind: note.kind,
                    timestamp: note.timestamp,
                    text: note.text,
                    y: y,
                    curveFraction: Self.curveFraction(at: y, series: series),
                    besideCapsule: capsuleYs.contains { capsuleY in
                        frame.collides(
                            with: TimelineGutterLabels.Frame(center: capsuleY, height: TimelineGutterLabels.doseLabelHeight),
                            gap: 0,
                        )
                    },
                )
            }

        // Milestones and the word-state read the effect curves' own phases, so
        // they are effect-mode only; body-load curves model no phases at all.
        let milestones = style.showsAxis && !pkCurves
            ? milestones(slice: slice, localY: localY, series: series, groups: groups, envelopes: envelopes)
            : []
        let wordState = nowY != nil ? self.wordState(
            nowY: nowY,
            hourTicks: hourTicks,
            groups: groups,
            mapHeight: mapHeight,
        ) : nil

        let heartRatePoints = Self.heartRatePoints(
            samples: heartRate,
            from: slice.bottomTime,
            to: slice.topTime,
            localY: localY,
        )

        return TimelineDayLayout(
            date: slice.date,
            isToday: slice.isToday,
            style: style,
            showsLiveEdge: showsLiveEdge,
            breakAbove: breakAbove,
            fadesAxisBelow: slice.breakBelow,
            cardGroups: groups,
            envelopes: envelopes,
            series: series,
            doseDots: doseDots,
            connectors: connectors,
            noteMarks: noteMarks,
            milestones: milestones,
            wordState: wordState,
            heartRate: heartRatePoints,
            hourTicks: hourTicks,
            compressionMarks: style.showsAxis ? Self.compressionMarks(
                runs: sliceCompressedRuns, localY: localY, from: reservedTop, to: mapHeight,
            ) : [],
            nowY: nowY,
            mapHeight: mapHeight,
            totalHeight: totalHeight,
        )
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

        let curvesChangedFrom = curvesChanged(since: previous)
        var sameStates = 0
        let sharedStates = min(statesByTime.count, previous.statesByTime.count)
        while sameStates < sharedStates, statesByTime[sameStates] == previous.statesByTime[sameStates] {
            sameStates += 1
        }
        var statesChangedFrom = Date.distantFuture
        if sameStates < statesByTime.count {
            statesChangedFrom = min(statesChangedFrom, statesByTime[sameStates].doseTimestamp)
        }
        if sameStates < previous.statesByTime.count {
            statesChangedFrom = min(statesChangedFrom, previous.statesByTime[sameStates].doseTimestamp)
        }
        let longestWindow = max(longestWindowSeconds, previous.longestWindowSeconds)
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
            guard !(now >= slice.bottomTime && now <= slice.topTime),
                  !(previous.now >= slice.bottomTime && previous.now <= slice.topTime)
            else { return nil }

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
                  statesChangedFrom > slice.topTime.addingTimeInterval(longestWindow)
            else { return nil }
            guard sameNotes || sliceNotes(in: slice) == previous.sliceNotes(in: old) else { return nil }
            guard sameHeartRate || sliceHeartRate(in: slice) == previous.sliceHeartRate(in: old) else { return nil }
            return layout
        }
    }

    /// The earliest dose time at which a curve differs from `previous`'s:
    /// before it, every substance has the same states with the same weights,
    /// drawn ends and colors in both. `.distantFuture` when none differs.
    /// `.distantPast` when a zero-order course differs, since it draws from
    /// one clearance pool over the whole log, and when a substance gains or
    /// loses its relative scale.
    private func curvesChanged(since previous: TimelineStripBuilder) -> Date {
        var changedFrom = Date.distantFuture
        for key in Set(statesBySubstance.keys).union(previous.statesBySubstance.keys) {
            let states = statesBySubstance[key] ?? []
            let old = previous.statesBySubstance[key] ?? []
            let weights = effectWeightsBySubstance[key] ?? []
            let oldWeights = previous.effectWeightsBySubstance[key] ?? []
            let ends = curveEndsBySubstance[key] ?? []
            let oldEnds = previous.curveEndsBySubstance[key] ?? []
            guard weights.count == states.count, ends.count == states.count,
                  oldWeights.count == old.count, oldEnds.count == old.count,
                  (relativeWeightsBySubstance[key] == nil) == (previous.relativeWeightsBySubstance[key] == nil)
            else { return .distantPast }
            var same = 0
            let shared = min(states.count, old.count)
            while same < shared, states[same] == old[same], weights[same] == oldWeights[same], ends[same] == oldEnds[same],
                  curveColor(of: states[same]) == previous.curveColor(of: old[same]) {
                same += 1
            }
            if same == states.count, same == old.count { continue }
            if zeroOrderDisplayCurvesBySubstance[key] != nil || previous.zeroOrderDisplayCurvesBySubstance[key] != nil {
                return .distantPast
            }
            // Each substance's states ascend by dose time, so every state
            // past the shared run is dosed at or after these two.
            if same < states.count {
                changedFrom = min(changedFrom, states[same].doseTimestamp)
            }
            if same < old.count {
                changedFrom = min(changedFrom, old[same].doseTimestamp)
            }
        }
        return changedFrom
    }

    /// The notes ``layout(sliceAt:)`` marks in `slice`.
    private func sliceNotes(in slice: Slice) -> [Note] {
        notes.filter { $0.timestamp >= slice.bottomTime && $0.timestamp < slice.topTime }
    }

    /// The samples ``heartRatePoints(samples:from:to:localY:)`` reads for
    /// `slice`.
    private func sliceHeartRate(in slice: Slice) -> ArraySlice<HeartRateSample> {
        let lower = Self.firstIndex(in: heartRate) { $0.date >= slice.bottomTime }
        let upper = Self.firstIndex(in: heartRate) { $0.date >= slice.topTime }
        return lower < upper ? heartRate[lower ..< upper] : []
    }

    /// The compressed runs overlapping `slice`, found by binary search: the
    /// runs are ascending and disjoint, and a long log has thousands.
    private func compressedRuns(slice: Slice) -> ArraySlice<DateInterval> {
        let runs = map.compressedRuns
        let lower = Self.firstIndex(in: runs) { $0.end > slice.bottomTime }
        let upper = Self.firstIndex(in: runs) { $0.start >= slice.topTime }
        return lower < upper ? runs[lower ..< upper] : []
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

    /// The heart-rate band the lane maps: 40 bpm sits on the axis, 160 bpm at
    /// the trace's full width. Beyond either end the trace flattens rather
    /// than running out of the lane.
    static let heartRateRange: ClosedRange<Double> = 40 ... 160

    /// Fewer samples than this in a slice is a scatter, not a line, so the
    /// trace is skipped there.
    static let minimumHeartRateSamples = 6

    /// One slice's heart-rate samples as lane points. Empty when too few
    /// samples fall in the slice to read as a trace.
    ///
    /// `samples` must be ascending by date, as the builder keeps them: the
    /// slice's run is found by binary search, because a fortnight of wrist
    /// readings scanned once per slice is quadratic in the log's length.
    static func heartRatePoints(
        samples: [HeartRateSample],
        from bottomTime: Date,
        to topTime: Date,
        localY: (Date) -> CGFloat,
    ) -> [TimelineDayLayout.CurvePoint] {
        let lower = firstIndex(in: samples) { $0.date >= bottomTime }
        let upper = firstIndex(in: samples) { $0.date >= topTime }
        guard upper - lower >= minimumHeartRateSamples else { return [] }
        let inSlice = samples[lower ..< upper]
        let low = heartRateRange.lowerBound
        let span = heartRateRange.upperBound - low
        return inSlice
            .map { sample in
                TimelineDayLayout.CurvePoint(
                    y: localY(sample.date),
                    v: min(max((sample.bpm - low) / span, 0), 1),
                )
            }
            .sorted { $0.y < $1.y }
    }

    /// The first index whose element satisfies `isAtOrPast`, or `endIndex`
    /// when none does. `isAtOrPast` must be false for a prefix of `elements`
    /// and true for the rest.
    private static func firstIndex<T>(in elements: [T], where isAtOrPast: (T) -> Bool) -> Int {
        var low = 0
        var high = elements.count
        while low < high {
            let mid = (low + high) / 2
            if isAtOrPast(elements[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }

    /// How far into the lane the widest curve reaches at `y`, `0…1` — what a
    /// note placed there has to clear. Points bracketing `y` are interpolated,
    /// so a note between two samples reads the curve at its own height.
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

    // MARK: Milestones

    /// The phase boundaries of a dose that is running alone, marked in the
    /// lane beside its own curve.
    ///
    /// Single-substance by construction: with two curves in the lane a lone
    /// `↗` says nothing about which of them turned. A dose earns marks only
    /// while no other dose's effect window overlaps its own — stricter than
    /// "one dose in the slice", and looser in the case that matters: a morning
    /// dose whose curve has run out before the afternoon one lands still earns
    /// its own set, and so does the afternoon one.
    private func milestones(
        slice: Slice,
        localY: (Date) -> CGFloat,
        series: [TimelineDayLayout.CurveSeries],
        groups: [TimelineDayLayout.CardGroup],
        envelopes: [TimelineDayLayout.SessionEnvelope],
    ) -> [TimelineDayLayout.Milestone] {
        let cardSpans = groups.map { (top: $0.topY, bottom: $0.bottomY) }
            + envelopes.map { (top: $0.yStart, bottom: $0.yEnd) }
        let window = Self.milestoneWindow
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
        for state in states(endingAfter: slice.bottomTime, startingBy: slice.topTime) {
            let own = window(state)
            guard own.end >= slice.bottomTime, own.start <= slice.topTime else { continue }
            let alone = !states(endingAfter: own.start, startingBy: own.end).contains { other in
                guard other.doseTimestamp != state.doseTimestamp || other.substanceName != state.substanceName else { return false }
                return window(other).intersects(own)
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
                guard t >= slice.bottomTime, t < slice.topTime else { continue }
                let y = localY(t)
                result.append(TimelineDayLayout.Milestone(
                    doseKey: doseKey,
                    kind: kind,
                    time: t,
                    y: y,
                    curveFraction: Self.curveFraction(at: y, series: series),
                    affectsSleep: sleep,
                    clearOfCards: TimelineMilestoneLane.clearOfCards(y: y, spans: cardSpans),
                ))
            }
        }
        return TimelineMilestoneLane.thinned(result)
    }

    /// A state's effect window, as the milestones read it: from the dose to
    /// the end of its effects, a minute at the least.
    private static func milestoneWindow(_ state: ActiveSubstanceState) -> DateInterval {
        DateInterval(start: state.doseTimestamp, duration: max(state.totalMinutes, 1) * 60)
    }

    /// The states that can overlap `[start, end]`: dosed by `end`, and no
    /// earlier than the longest window before `start`. A superset; callers
    /// test each one's own window.
    private func states(endingAfter start: Date, startingBy end: Date) -> ArraySlice<ActiveSubstanceState> {
        let from = start.addingTimeInterval(-longestWindowSeconds)
        let lower = Self.firstIndex(in: statesByTime) { $0.doseTimestamp >= from }
        let upper = Self.firstIndex(in: statesByTime) { $0.doseTimestamp > end }
        return lower < upper ? statesByTime[lower ..< upper] : []
    }

    /// The gutter word for the one dose running at `now`: nothing while
    /// several are running, and nothing when the row it would take is already
    /// spoken for by an hour label or a dose capsule. It is a courtesy on a
    /// crowded strip, so it yields rather than overprints.
    private func wordState(
        nowY: CGFloat?,
        hourTicks: [TimelineDayLayout.HourTick],
        groups: [TimelineDayLayout.CardGroup],
        mapHeight: CGFloat,
    ) -> TimelineDayLayout.WordState? {
        guard style.showsAxis, !pkCurves, let nowY else { return nil }
        let running = states(endingAfter: now, startingBy: now).filter { state in
            let elapsed = now.timeIntervalSince(state.doseTimestamp) / 60
            return elapsed >= 0 && elapsed <= state.totalMinutes
        }
        guard running.count == 1, let state = running.first else { return nil }

        let height = TimelineGutterLabels.hourLabelHeight
        let y = nowY + (TimelineGutterLabels.nowLabelHeight + height) / 2 + TimelineGutterLabels.gap
        guard y <= mapHeight - height / 2 else { return nil }
        let frame = TimelineGutterLabels.Frame(center: y, height: height)
        let occupied = hourTicks.filter { $0.label != nil }.map(\.y)
            + groups.filter(\.showsTimeLabel).map(\.labelY)
        guard occupied.allSatisfy({
            !frame.collides(with: TimelineGutterLabels.Frame(center: $0, height: height))
        }) else { return nil }

        return TimelineDayLayout.WordState(
            state: state,
            elapsedMinutes: now.timeIntervalSince(state.doseTimestamp) / 60,
            y: y,
        )
    }

    // MARK: Hour ruler

    /// A gridline for every hour that fits (≥8 pt apart; in a compressed gap
    /// they bunch). Labels go only on hours at the strip's scale, never inside
    /// a compressed run, and thin out around the day tag, dose capsules, the
    /// "Now" tag, each other, and any label a displaced card has pushed out of
    /// time order.
    private func hourTicks(
        slice: Slice,
        localY: (Date) -> CGFloat,
        mapHeight: CGFloat,
        reservedTop: CGFloat,
        groups: [TimelineDayLayout.CardGroup],
        nowY: CGFloat?,
        compressedRuns: ArraySlice<DateInterval>,
    ) -> [TimelineDayLayout.HourTick] {
        let calendar = Calendar.current
        guard var t = calendar.dateInterval(of: .hour, for: slice.bottomTime)?.end else { return [] }

        let labels = groups.map { (time: $0.representativeTime, y: $0.timeY) }
        let visibleDoseYs = groups.filter(\.showsTimeLabel).map(\.labelY)
        let labelHalf = TimelineGutterLabels.hourLabelHeight / 2
        let labelSpacing = TimelineGutterLabels.hourLabelHeight + TimelineGutterLabels.gap
        var ticks: [TimelineDayLayout.HourTick] = []
        var lastTickY: CGFloat = .infinity
        var lastLabelY: CGFloat = .infinity
        while t <= slice.topTime {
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

    // MARK: Effect curves

    /// Samples every substance's **acute effect intensity** on a y-grid
    /// derived from the global map — the same phase-based curves the journal
    /// cards and session detail draw, so a dose's spine curve ends when its
    /// effects end, not when the last molecule clears (that's the %-badge's
    /// and In Your System's job). By default the width is the dose's strength
    /// on its substance's ladder — `amount / heavy`, so a heavy dose reaches
    /// the lane's edge and a common one sits well inside it — which makes
    /// widths comparable across substances and days alike. A relative
    /// ``TimelineCurveScale`` instead measures each dose against the
    /// substance's largest recent one (``relativeWeights(states:lookback:)``):
    /// widths then compare a substance with itself, and a lone dose fills the
    /// lane.
    private mutating func curveSeries(slice: Slice, localY: (Date) -> CGFloat) -> [TimelineDayLayout.CurveSeries] {
        // Sample grid over the slice's time range, denser where the map is
        // stretched: walk global segments clipped to the slice.
        var grid: [(t: Date, y: CGFloat)] = []
        var segStart = slice.bottomTime
        let mapTimes = map.times
        guard !mapTimes.isEmpty else { return [] }
        while segStart < slice.topTime {
            var lo = 0
            var hi = mapTimes.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if mapTimes[mid] <= segStart { lo = mid } else { hi = mid }
            }
            let segEnd = min(mapTimes[hi], slice.topTime)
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
        grid.append((t: slice.topTime, y: localY(slice.topTime)))
        grid.sort { $0.y < $1.y }

        let result: [TimelineDayLayout.CurveSeries] = if pkCurves {
            pkSeries(slice: slice, grid: grid)
        } else {
            effectSeries(slice: slice, grid: grid)
        }

        // Widest fills draw first so a slim spike is never buried under a
        // broad neighbor. Curves of equal area keep the order of their
        // substances' keys, so every build of the same entries draws alike.
        let areas = result.map { $0.points.reduce(0) { $0 + $1.v } }
        return result.indices
            .sorted { areas[$0] == areas[$1] ? $0 < $1 : areas[$0] > areas[$1] }
            .map { result[$0] }
    }

    private mutating func effectSeries(slice: Slice, grid: [(t: Date, y: CGFloat)]) -> [TimelineDayLayout.CurveSeries] {
        var result: [TimelineDayLayout.CurveSeries] = []
        for (key, states) in statesBySubstance.sorted(by: { $0.key < $1.key }) {
            if let curve = zeroOrderDisplayCurvesBySubstance[key], let first = states.first {
                let values = grid.map { curve.value(at: $0.t) }
                guard (values.max() ?? 0) > Self.minimumVisibleIntensity else { continue }
                result.append(TimelineDayLayout.CurveSeries(
                    color: curveColor(of: first),
                    points: Self.trimmed(zip(grid, values).map { TimelineDayLayout.CurvePoint(y: $0.y, v: min($1, 1)) }),
                    isUnscaled: relativeWeightsBySubstance[key] == nil && states.allSatisfy(\.doseIsUnscaled),
                    label: first.displayLabel(),
                    valueBelow: min(curve.value(at: slice.bottomTime.addingTimeInterval(-60)), 1),
                ))
                continue
            }
            let ends = curveEndsBySubstance[key] ?? states.map(Self.drawMinutes(for:))
            // Only states whose drawn curve overlaps this slice contribute:
            // in time order, those from the oldest the longest curve can
            // carry into the slice to the last before its top.
            let longest = longestCurveEnd(key: key, ends: ends)
            let first = Self.firstIndex(in: states, notBefore: slice.bottomTime.addingTimeInterval(-longest * 60))
            let indices = states.indices[first...].prefix(while: { states[$0].doseTimestamp <= slice.topTime }).filter { i in
                states[i].doseTimestamp.addingTimeInterval(ends[i] * 60) >= slice.bottomTime
            }
            guard !indices.isEmpty else { continue }
            let relevant = indices.map { states[$0] }
            let relevantEnds = indices.map { ends[$0] }
            let weights = effectWeightsBySubstance[key].map { all in indices.map { all[$0] } }
                ?? relevant.map(\.doseIntensity)

            var values: [Double] = []
            var phases: [TimelineCurvePhase?] = []
            values.reserveCapacity(grid.count)
            phases.reserveCapacity(grid.count)
            var sliceMax = 0.0
            let stack = EffectStack(states: relevant, weights: weights, ends: relevantEnds)
            for sample in grid {
                let v = stack.value(at: sample.t)
                values.append(v)
                phases.append(Self.drawnPhase(at: sample.t, states: relevant, ends: relevantEnds))
                sliceMax = max(sliceMax, v)
            }

            guard sliceMax > Self.minimumVisibleIntensity else { continue }
            // With no ladder or no numeric dose there is no strength to read,
            // only the neutral `unknownIntensity`; the dotted stroke says so.
            // A relative scale reads measured amounts, while shape-only
            // (unknown/level) curves remain dotted under every scale.
            let isShapeOnly = relevant.allSatisfy(\.isShapeOnly)
            let isUnscaled = isShapeOnly || (relativeWeightsBySubstance[key] == nil && relevant.allSatisfy(\.doseIsUnscaled))

            let color = curveColor(of: relevant[0])
            // The weights already bring every stack within the lane; the clamp
            // only absorbs the residue of sampling the stack at its crests.
            let points = Self.trimmed(zip(grid, zip(values, phases)).map {
                TimelineDayLayout.CurvePoint(y: $0.y, v: min($1.0, 1), phase: $1.1)
            })
            let below = stack.value(at: slice.bottomTime.addingTimeInterval(-60))
            result.append(TimelineDayLayout.CurveSeries(
                color: color, points: points, isUnscaled: isUnscaled,
                label: relevant[0].displayLabel(),
                valueBelow: min(below, 1),
            ))
        }
        return result
    }

    /// The longest drawn curve among `key`'s states, in minutes, worked out
    /// once per build from its ``curveEndsBySubstance`` entry.
    private mutating func longestCurveEnd(key: String, ends: [Double]) -> Double {
        if let cached = longestCurveEndCache[key] { return cached }
        let longest = ends.max() ?? 0
        longestCurveEndCache[key] = longest
        return longest
    }

    /// The first index of the time-ordered `states` dosed at or after `date`.
    private nonisolated static func firstIndex(in states: [ActiveSubstanceState], notBefore date: Date) -> Int {
        var lo = 0, hi = states.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if states[mid].doseTimestamp < date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The palette's color for `state`'s substance, resolved once per build.
    private func curveColor(of state: ActiveSubstanceState) -> Color {
        curveColors[state.canonicalName] ?? SubstancePalette.color(for: state.canonicalName, colorMap: colorMap)
    }

    /// Body-load mode: half-life decay per substance, normalized to the
    /// substance's all-time stacked peak concentration. Long tails draw as
    /// long as they honestly persist — that's what this mode is for.
    private mutating func pkSeries(slice: Slice, grid: [(t: Date, y: CGFloat)]) -> [TimelineDayLayout.CurveSeries] {
        var result: [TimelineDayLayout.CurveSeries] = []
        for (key, substanceEntries) in entriesBySubstance.sorted(by: { $0.key < $1.key }) {
            guard let name = substanceEntries.first?.substance,
                  let pk = cachedPKConstants(key: key, name: name) else { continue }

            // The doses from the oldest the longest tail can carry into the
            // slice to the last before its top, each then held to its own tail.
            let reach = pkReach(key: key, entries: substanceEntries, name: name, pk: pk)
            let first = Self.firstIndex(in: reach.timestamps, notBefore: slice.bottomTime.addingTimeInterval(-reach.longestTailMinutes * 60))
            let end = Self.firstIndex(in: reach.timestamps, after: slice.topTime)
            let relevant: [(entry: DoseEntry, kinetics: DoseKinetics)] = first < end ? substanceEntries[first ..< end].compactMap { entry in
                guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { return nil }
                let tailMinutes = kinetics.tailMinutes(halfLives: 6)
                guard entry.timestamp >= slice.bottomTime.addingTimeInterval(-tailMinutes * 60) else { return nil }
                return (entry, kinetics)
            } : []
            guard !relevant.isEmpty else { continue }

            var values: [Double] = []
            values.reserveCapacity(grid.count)
            var sliceMax = 0.0
            for sample in grid {
                var conc = 0.0
                for item in relevant {
                    let elapsed = sample.t.timeIntervalSince(item.entry.timestamp) / 60
                    if elapsed >= 0 {
                        conc += doseWeight(item.entry) * item.kinetics.concentration(at: elapsed)
                    }
                }
                values.append(conc)
                sliceMax = max(sliceMax, conc)
            }

            let scale = globalPKPeak(key: key, name: name, pk: pk)
            guard scale > 0, sliceMax > scale * 0.03 else { continue }

            let color = SubstancePalette.color(for: name, colorMap: colorMap)
            let points = Self.trimmed(zip(grid, values).map {
                TimelineDayLayout.CurvePoint(y: $0.y, v: min($1 / scale, 1))
            })
            let belowTime = slice.bottomTime.addingTimeInterval(-60)
            let below = relevant.reduce(0.0) { conc, item in
                let elapsed = belowTime.timeIntervalSince(item.entry.timestamp) / 60
                guard elapsed >= 0 else { return conc }
                return conc + doseWeight(item.entry) * item.kinetics.concentration(at: elapsed)
            }
            result.append(TimelineDayLayout.CurveSeries(
                color: color, points: points,
                label: CustomSubstanceStore.shared.displayName(for: name),
                valueBelow: min(below / scale, 1),
            ))
        }
        return result
    }

    /// The series without its leading and trailing zero runs (one zero point
    /// kept at each end so the curve still lands on the axis). Otherwise a
    /// curve's silent stretch before its dose draws as a colored line down
    /// the axis.
    private static func trimmed(_ points: [TimelineDayLayout.CurvePoint]) -> [TimelineDayLayout.CurvePoint] {
        guard let first = points.firstIndex(where: { $0.v > 0 }),
              let last = points.lastIndex(where: { $0.v > 0 }) else { return [] }
        return Array(points[max(first - 1, 0) ... min(last + 1, points.count - 1)])
    }

    /// ``TimelineActivity/resolvePKConstants(key:name:)`` memoized across slices.
    private mutating func cachedPKConstants(key: String, name: String) -> TimelineActivity.PKConstants? {
        if let cached = pkConstantsCache[key] { return cached }
        let resolved = TimelineActivity.resolvePKConstants(key: key, name: name)
        pkConstantsCache[key] = resolved
        return resolved
    }

    /// Per-entry ``DoseKinetics`` memoized across slices.
    private mutating func cachedKinetics(
        for entry: DoseEntry,
        key: String,
        name: String,
        pk: TimelineActivity.PKConstants,
    ) -> DoseKinetics? {
        let id = entry.persistentModelID
        if let cached = pkKineticsCache[id] { return cached }
        let substance: Substance?
        if let cached = pkSubstanceCache[key] {
            substance = cached
        } else {
            substance = SubstanceLibrary.lookup(name)
            pkSubstanceCache[key] = substance
        }
        let resolved = TimelineActivity.resolveKinetics(for: entry, substance: substance, baseConstants: pk)
        pkKineticsCache[id] = resolved
        return resolved
    }

    /// PK mode: the doses of `key` in time order and the longest six-half-life
    /// tail among them, resolved once per build.
    private mutating func pkReach(
        key: String, entries: [DoseEntry], name: String, pk: TimelineActivity.PKConstants,
    ) -> (timestamps: [Date], longestTailMinutes: Double) {
        if let cached = pkReachCache[key] { return cached }
        var longest = 0.0
        for entry in entries {
            guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { continue }
            longest = max(longest, kinetics.tailMinutes(halfLives: 6))
        }
        let reach = (entries.map(\.timestamp), longest)
        pkReachCache[key] = reach
        return reach
    }

    /// The first index of the ascending `dates` at or after `date`.
    private nonisolated static func firstIndex(in dates: [Date], notBefore date: Date) -> Int {
        var lo = 0, hi = dates.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if dates[mid] < date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The first index of the ascending `dates` after `date`.
    private nonisolated static func firstIndex(in dates: [Date], after date: Date) -> Int {
        var lo = 0, hi = dates.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if dates[mid] <= date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// PK mode: the substance's all-time stacked peak concentration,
    /// evaluated at each dose's own peak moment. Cached — the normalization
    /// scale for every slice.
    private mutating func globalPKPeak(key: String, name: String, pk: TimelineActivity.PKConstants) -> Double {
        if let cached = peakCache["pk|\(key)"] { return cached }
        let substanceEntries = entriesBySubstance[key] ?? []
        let modeled: [PKDose] = substanceEntries.compactMap { entry in
            guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { return nil }
            return PKDose(timestamp: entry.timestamp, weight: doseWeight(entry), kinetics: kinetics)
        }
        let peak = Self.stackedPeak(of: modeled)
        peakCache["pk|\(key)"] = peak
        return peak
    }

    /// One dose as body-load mode stacks it.
    nonisolated struct PKDose {
        let timestamp: Date
        let weight: Double
        let kinetics: DoseKinetics
    }

    /// The half-lives past which a dose leaves out of ``stackedPeak(of:)``:
    /// its central amount is under 0.1% of the dose by then, kt·e^(−kt) = 0.06%
    /// when absorption and elimination run at one rate.
    nonisolated static let stackedPeakTailHalfLives = 14.0

    /// The highest stacked central amount of `doses`, in time order, read at
    /// each dose's own peak: the sum there of every dose taken before it whose
    /// ``stackedPeakTailHalfLives`` tail still reaches it.
    nonisolated static func stackedPeak(of doses: [PKDose]) -> Double {
        let tails = doses.map { $0.kinetics.tailMinutes(halfLives: stackedPeakTailHalfLives) }
        let longest = tails.max() ?? 0
        let timestamps = doses.map(\.timestamp)
        var peak = 0.0
        for anchor in doses {
            let t = anchor.timestamp.addingTimeInterval(anchor.kinetics.peakMinutes * 60)
            let first = firstIndex(in: timestamps, notBefore: t.addingTimeInterval(-longest * 60))
            let end = firstIndex(in: timestamps, after: t)
            var conc = 0.0
            for index in first ..< end {
                let elapsed = t.timeIntervalSince(timestamps[index]) / 60
                guard elapsed <= tails[index] else { continue }
                conc += doses[index].weight * doses[index].kinetics.concentration(at: elapsed)
            }
            peak = max(peak, conc)
        }
        return peak
    }

    private func doseWeight(_ entry: DoseEntry) -> Double {
        pkDoseWeights[entry.persistentModelID] ?? 0
    }

    /// Series grouping key separating shape-only (unknown/level) doses from
    /// measured doses of the same substance so a measured solid curve and an
    /// unmeasured dotted timing curve never merge.
    private nonisolated static func seriesKey(for state: ActiveSubstanceState) -> String {
        let base = state.substanceName.lowercased()
        return state.isShapeOnly ? "\(base)|shape-only" : base
    }

    /// Stacked effect intensity for one substance at `t` — each dose's
    /// phase-curve shape scaled by its weight (`weights[i]` for `states[i]`),
    /// summed, each drawn up to `ends[i]` minutes past its dose. Unit weight
    /// would send every dose to the lane cap and flatten the peaks. Shape-only
    /// (unknown/level) series take the upper envelope so overlapping unmeasured
    /// doses remain at neutral height.
    nonisolated static func effectValue(at t: Date, states: [ActiveSubstanceState], weights: [Double], ends: [Double]) -> Double {
        EffectStack(states: states, weights: weights, ends: ends).value(at: t)
    }

    /// ``effectValue(at:states:weights:ends:)`` for one stack sampled many
    /// times: the zero-order course and each dose's fitted curve are resolved
    /// once, in `init`.
    nonisolated struct EffectStack {
        private let display: ZeroOrderDisplayCurve?
        private let timestamps: [Date]
        private let curves: [TimelineCurveModel.IntensityCurve]
        private let weights: [Double]
        private let ends: [Double]
        private let shapeOnly: Bool

        init(states: [ActiveSubstanceState], weights: [Double], ends: [Double]) {
            display = TimelineCurveModel.zeroOrderDisplayCurve(for: states, weights: weights)
            let count = display == nil ? min(states.count, weights.count, ends.count) : 0
            timestamps = states.prefix(count).map(\.doseTimestamp)
            curves = states.prefix(count).map(TimelineCurveModel.IntensityCurve.init(for:))
            self.weights = Array(weights.prefix(count))
            self.ends = Array(ends.prefix(count))
            shapeOnly = !states.isEmpty && states.allSatisfy(\.isShapeOnly)
        }

        func value(at t: Date) -> Double {
            if let display { return display.value(at: t) }
            var total = 0.0
            for i in curves.indices {
                let minutes = t.timeIntervalSince(timestamps[i]) / 60
                guard minutes >= 0, minutes <= ends[i] else { continue }
                let value = weights[i] * curves[i].value(at: minutes)
                total = shapeOnly ? max(total, value) : total + value
            }
            return total
        }
    }

    /// The stroke phase at `t`: ``TimelineCurvePhase/phase(at:states:)``, and
    /// on a drawn tail past a dose's modeled total (`ends[i]`, see
    /// ``drawMinutes(for:)``) the phase that total ended in, so the tail keeps
    /// its color instead of reverting to the substance's own.
    nonisolated static func drawnPhase(at t: Date, states: [ActiveSubstanceState], ends: [Double]) -> TimelineCurvePhase? {
        if let phase = TimelineCurvePhase.phase(at: t, states: states) { return phase }
        var newest: (start: Date, phase: TimelineCurvePhase)?
        for (state, end) in zip(states, ends) {
            let minutes = t.timeIntervalSince(state.doseTimestamp) / 60
            guard minutes > state.totalMinutes, minutes <= end,
                  let phase = TimelineCurvePhase.phase(minutes: state.totalMinutes, of: state) else { continue }
            if newest.map({ state.doseTimestamp > $0.start }) ?? true {
                newest = (state.doseTimestamp, phase)
            }
        }
        return newest?.phase
    }

    /// Minutes after the dose its curve is drawn to: the effect window, or
    /// further while the shape is still above baseline at the window's end,
    /// out to where it has settled onto the axis
    /// (``TimelineCurveModel/curveExtent(for:)``, about 1.5 % of the crest).
    /// A profile's `totalMinutes` can fall where the shape still stands at a
    /// seventh of its crest (kratom); ending there would draw a vertical cut.
    nonisolated static func drawMinutes(for state: ActiveSubstanceState) -> Double {
        max(state.totalMinutes, TimelineCurveModel.curveExtent(for: state))
    }

    /// ``drawMinutes(for:)`` cut short where the curve, drawn at `weight` of the
    /// lane, falls below ``minimumVisibleIntensity`` of it. A dose drawn at a
    /// quarter of the lane otherwise spends its last hours as a sliver a point
    /// wide (20 mg of memantine would trail four hours of it), because the shape
    /// lands on the axis relative to its own crest, not to the lane. A dose
    /// that never clears the bar keeps its full end; the slice skips it anyway.
    nonisolated static func visibleDrawMinutes(for state: ActiveSubstanceState, weight: Double, drawEnd: Double) -> Double {
        guard weight > 0 else { return drawEnd }
        let fraction = minimumVisibleIntensity / weight
        guard fraction < 1 else { return drawEnd }
        return min(drawEnd, TimelineCurveModel.fallMinutes(for: state, toFraction: fraction))
    }

    /// How long a dose's effect curve, drawn at `weight` of the lane, holds the
    /// strip's live edge open: until it narrows below ``liveEdgeIntensity`` of
    /// the lane, or to half its own crest for a dose too light to reach that,
    /// and never past `drawEnd`. A long half-life's tail (memantine's) is
    /// drawn down to a sliver; held to that, the edge would stand most of a
    /// screen of empty hours above Now.
    nonisolated static func liveEdgeMinutes(for state: ActiveSubstanceState, weight: Double, drawEnd: Double) -> Double {
        guard weight > 0 else { return drawEnd }
        let fraction = min(liveEdgeIntensity / weight, 0.5)
        return min(drawEnd, TimelineCurveModel.fallMinutes(for: state, toFraction: fraction))
    }

    /// Per-dose divisors that keep one substance's stacked curve within the
    /// lane, for `states` in ascending time order with their `weights` and
    /// drawn `ends` (minutes).
    ///
    /// Each weight caps its own dose at the lane's edge, but a redose stacks
    /// on a curve still running, and the sum can pass it. A dose is divided by
    /// the tallest stacked value its own drawn curve passes through — sampled
    /// at the come-up end, crest and peak end of every dose overlapping it —
    /// and never by less than 1. Every dose running at a moment is divided by
    /// at least the stack there, so the sum stays at or under the edge; a dose
    /// that overlaps no other keeps exactly its weight. Dividing per dose, not
    /// per moment, keeps the curve
    /// continuous where the divisor changes.
    nonisolated static func stackDivisors(states: [ActiveSubstanceState], weights: [Double], ends: [Double]) -> [Double] {
        guard weights.count == states.count, ends.count == states.count else {
            return Array(repeating: 1, count: states.count)
        }
        let longest = ends.max() ?? 0
        return states.indices.map { i in
            let start = states[i].doseTimestamp
            let end = start.addingTimeInterval(ends[i] * 60)
            // Sorted by dose time: an overlapping dose started at most one
            // longest curve earlier, and no later than this curve's end.
            let earliest = start.addingTimeInterval(-longest * 60)
            var lo = i
            while lo > 0, states[lo - 1].doseTimestamp >= earliest {
                lo -= 1
            }
            var hi = i
            while hi + 1 < states.count, states[hi + 1].doseTimestamp <= end {
                hi += 1
            }
            let peers = (lo ... hi).filter { j in
                states[j].doseTimestamp.addingTimeInterval(ends[j] * 60) >= start
            }
            guard peers.count > 1 else { return 1 }
            let peerStates = peers.map { states[$0] }
            let peerWeights = peers.map { weights[$0] }
            let peerEnds = peers.map { ends[$0] }
            var tallest = 0.0
            let stack = EffectStack(states: peerStates, weights: peerWeights, ends: peerEnds)
            for peer in peerStates {
                let crest = (peer.comeupEndMinutes + peer.peakEndMinutes) / 2
                for minutes in [peer.comeupEndMinutes, crest, peer.peakEndMinutes] {
                    let t = peer.doseTimestamp.addingTimeInterval(minutes * 60)
                    guard t >= start, t <= end else { continue }
                    tallest = max(tallest, stack.value(at: t))
                }
            }
            return max(1, tallest)
        }
    }

    /// One substance's per-dose curve weights under a relative
    /// ``TimelineCurveScale``, for `states` in ascending time order.
    ///
    /// A dose weighs its amount on the ladder (``ActiveSubstanceState/doseMagnitude``,
    /// uncapped so doses past heavy still rank), or its raw amount when the
    /// substance has no ladder. The curves stack those weights, and each
    /// dose's crest — the stacked value midway through its peak — is a
    /// candidate reference. A dose is then divided by the tallest crest among
    /// the doses in `lookback` before it, itself included (every dose, before
    /// or after, when `lookback` is infinite), so the largest recent dose
    /// reaches the lane's edge. Dividing per dose, not per moment, keeps the
    /// stacked curve continuous where the reference changes.
    static func relativeWeights(states: [ActiveSubstanceState], lookback: TimeInterval) -> [Double] {
        guard !states.isEmpty else { return [] }
        // Raw amounts only when no dose can be read on a ladder and every dose
        // carries a numeric amount; an unknown-amount dose has no number to rank.
        let usesAmount = states.allSatisfy { $0.doseIsUnscaled && $0.amount > 0 }
        let raw = states.map { usesAmount ? $0.amount : $0.doseMagnitude }
        let ends = states.map(drawMinutes(for:))
        let longest = ends.max() ?? 0

        let crests = states.indices.map { j in
            let state = states[j]
            let crest = state.doseTimestamp.addingTimeInterval(
                (state.comeupEndMinutes + state.peakEndMinutes) / 2 * 60,
            )
            // Only doses taken within the longest effect before the crest can
            // still be running at it.
            let earliest = crest.addingTimeInterval(-longest * 60)
            var lo = j
            while lo > 0, states[lo - 1].doseTimestamp >= earliest {
                lo -= 1
            }
            var hi = j
            while hi + 1 < states.count, states[hi + 1].doseTimestamp <= crest {
                hi += 1
            }
            return effectValue(at: crest, states: Array(states[lo ... hi]), weights: Array(raw[lo ... hi]), ends: Array(ends[lo ... hi]))
        }

        if lookback.isInfinite {
            let reference = crests.max() ?? 0
            return raw.map { reference > 0 ? $0 / reference : 0 }
        }
        return states.indices.map { i in
            let earliest = states[i].doseTimestamp.addingTimeInterval(-lookback)
            var reference = crests[i]
            var j = i
            while j > 0, states[j - 1].doseTimestamp >= earliest {
                j -= 1
                reference = max(reference, crests[j])
            }
            return reference > 0 ? raw[i] / reference : 0
        }
    }

    /// A slice skips a substance whose stacked intensity never rises above
    /// this — the last sliver of a curve ending just past the slice's edge.
    private nonisolated static let minimumVisibleIntensity = 0.02

    /// The share of the lane below which a curve no longer holds the strip's
    /// live edge open: narrow enough to be the tail, wide enough to see.
    private nonisolated static let liveEdgeIntensity = 0.1

    // MARK: Static helpers

    /// Keeps a session run's envelope inside its slice. `limit` is the
    /// lowest y the run's last bubble may reach. A run whose stack runs past
    /// it is first pulled up, oldest group first and each only as far as the
    /// group below requires — a bubble floating above its moment is what
    /// its connector is for. When the run's newest group hits `floor` (the
    /// day tag, or the group above) and the stack still overruns, the
    /// bubbles past the limit are hidden behind the envelope's "+n more"
    /// footer; the first bubble always shows.
    static func fitRun(
        _ groups: inout [TimelineDayLayout.CardGroup],
        sessionID: UUID,
        range: ClosedRange<Int>,
        floor: CGFloat,
        limit: CGFloat,
    ) -> TimelineDayLayout.SessionEnvelope {
        let lo = range.lowerBound
        let hi = range.upperBound
        if groups[hi].bottomY > limit {
            groups[hi].topY = min(groups[hi].topY, limit - groups[hi].height)
            for k in stride(from: hi - 1, through: lo, by: -1) {
                groups[k].topY = min(groups[k].topY, groups[k + 1].topY - TimelineDayLayout.groupGap - groups[k].height)
            }
            if groups[lo].topY < floor {
                groups[lo].topY = floor
                for k in stride(from: lo + 1, through: hi, by: 1) {
                    groups[k].topY = max(groups[k].topY, groups[k - 1].bottomY + TimelineDayLayout.groupGap)
                }
            }
        }

        var hidden = 0
        var lastVisibleBottom = groups[lo].topY + groups[lo].cardHeight
        for k in lo ... hi {
            var visible = 0
            for i in groups[k].items.indices {
                let bottom = groups[k].topY
                    + CGFloat(i + 1) * groups[k].cardHeight
                    + CGFloat(i) * TimelineDayLayout.cardSpacing
                guard bottom <= limit || (k == lo && i == 0) else { break }
                visible = i + 1
                lastVisibleBottom = bottom
            }
            groups[k].hiddenItemCount = groups[k].items.count - visible
            hidden += groups[k].hiddenItemCount
        }
        return TimelineDayLayout.SessionEnvelope(
            id: sessionID,
            yStart: groups[lo].topY - TimelineDayLayout.envelopePad,
            yEnd: lastVisibleBottom + TimelineDayLayout.envelopePad + TimelineDayLayout.envelopeFooterHeight,
            hiddenDoseCount: hidden,
        )
    }

    private static func makeGroups(
        dayEntries: [DoseEntry],
        resolved: Resolved,
        cardHeight: CGFloat,
    ) -> [TimelineDayLayout.CardGroup] {
        // A dose the resolver skipped was deleted while it ran: it has no card,
        // and its fields are never read again.
        let rawDayItems = dayEntries.compactMap { entry -> (item: TimelineDayLayout.CardItem, sessionID: UUID?)? in
            let id = entry.persistentModelID
            return resolved.items[id].map { ($0, resolved.sessionIDs[id]) }
        }
        .sorted { $0.item.timestamp < $1.item.timestamp }

        let candidates = rawDayItems.map { entry in
            CompoundEntryGrouping.Candidate(
                id: entry.item.id,
                substance: entry.item.substance,
                combinationName: entry.item.combinationName,
                productName: entry.item.productName,
                timestamp: entry.item.timestamp,
                sessionID: entry.sessionID,
            )
        }
        let dayItems: [(item: TimelineDayLayout.CardItem, sessionID: UUID?)] = CompoundEntryGrouping.group(candidates).map { row in
            switch row {
            case let .single(index):
                return rawDayItems[index]
            case let .compound(compound):
                let ingredients = compound.indices.map { rawDayItems[$0].item }
                let collapsed = TimelineDayLayout.CardItem(
                    compoundID: compound.id,
                    name: compound.name,
                    timestamp: compound.timestamp,
                    ingredients: ingredients,
                )
                return (collapsed, compound.sessionID)
            }
        }

        var groups: [TimelineDayLayout.CardGroup] = []
        var currentBatch: [(item: TimelineDayLayout.CardItem, sessionID: UUID?)] = []
        func flushBatch() {
            guard let first = currentBatch.first else { return }
            groups.append(TimelineDayLayout.CardGroup(
                id: first.item.id,
                items: currentBatch.reversed().map(\.item),
                representativeTime: currentBatch[currentBatch.count / 2].item.timestamp,
                sessionID: first.sessionID,
                cardHeight: cardHeight,
            ))
            currentBatch = []
        }
        for dose in dayItems {
            if let prev = currentBatch.last,
               dose.item.timestamp.timeIntervalSince(prev.item.timestamp) > 5 * 60 {
                flushBatch()
            }
            currentBatch.append(dose)
        }
        flushBatch()
        return groups.reversed()
    }
}
