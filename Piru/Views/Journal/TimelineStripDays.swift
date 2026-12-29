import SwiftData
import SwiftUI

/// One day of the strip: its groups (newest first) and its time range
/// [bottomTime, topTime) on the strip.
struct StripSlice: Equatable {
    let date: Date
    let isToday: Bool
    let topTime: Date
    let bottomTime: Date
    let groups: [TimelineDayLayout.CardGroup]
    /// Whole days are skipped between this slice's top and the next newer
    /// one: the strip breaks above it.
    let breakAbove: Bool
    /// The next older slice starts after a break: the axis fades out at this
    /// slice's bottom.
    let breakBelow: Bool

    /// Whether `date` lies in the slice, its top included.
    func holds(_ date: Date) -> Bool {
        date >= bottomTime && date <= topTime
    }
}

/// The strip's journal days, newest first, and the time map they share.
///
/// Slices are journal days (`Calendar.journalDay`): keyed by the date a day
/// is named after, spanning from its Day Starts At hour to the next.
struct StripDays {
    /// Newest first.
    let slices: [StripSlice]
    let map: TimelineTimeMap

    /// The days of `entries` in `calendar`, each dose's bubble from
    /// `resolved`, at `now`.
    /// `modeledCurves` are how long each curve holds the live edge open and
    /// `activeIntervals` the spans compression must leave at the uniform
    /// scale. `nil` when no dose has a journal day.
    init?(
        entries: [DoseEntry],
        resolved: TimelineStripBuilder.Resolved,
        bubbleStyle: TimelineBubbleStyle,
        modeledCurves: [DateInterval],
        activeIntervals: [DateInterval],
        newestDose: Date,
        zoom: Double,
        compressGaps: Bool,
        calendar: Calendar,
        now: Date,
    ) {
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
        // where the longest still-running curve ends plus a margin
        // (``stripEnd(now:modeledCurves:newestDose:)``).
        let globalStart = byDay[oldestDay]!.map(\.timestamp).min()!.addingTimeInterval(-5 * 60)
        let globalEnd = Self.stripEnd(now: now, modeledCurves: modeledCurves, newestDose: newestDose)
        // Hours past today's end belong to tomorrow's slice, so they sit under
        // its own tag rather than above Now under "Today".
        let tomorrow = calendar.journalDay(after: today)
        if globalEnd > dayStart(tomorrow), !dayDates.contains(tomorrow) {
            dayDates = (dayDates + [tomorrow]).sorted(by: >)
        }

        let activeByDay: [Date: Date] = Dictionary(
            activeIntervals.map { (calendar.journalDay(for: $0.start, boundaryHour: boundaryHour), $0.end) },
            uniquingKeysWith: { Swift.max($0, $1) },
        )

        // Slices, newest first. A slice runs from its day's start up to the
        // next newer dosed day's start; when whole days lie between the two
        // and compression is on, the slice instead ends where its day's
        // activity ends (its day's end at the earliest) and the skipped days
        // become a break. The newest slice runs to the strip's live edge.
        var slices: [StripSlice] = []
        let cardHeight = TimelineDoseBubble.height(for: bubbleStyle)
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
            slices.append(StripSlice(
                date: day,
                isToday: day == today,
                topTime: topTime,
                bottomTime: bottomTime,
                groups: Self.makeGroups(dayEntries: byDay[day] ?? [], resolved: resolved, cardHeight: cardHeight),
                breakAbove: breakAbove,
                breakBelow: slices.last?.breakAbove ?? false,
            ))
        }
        slices.reverse()
        self.slices = slices

        // Global map: uniform points-per-minute, with dead time capped
        // (unless compression is off) and every curve's active span left at
        // the uniform scale. Every slice boundary, group anchor, curve edge,
        // and "now" is a breakpoint.
        let ppm = TimelineDayLayout.basePointsPerMinute * CGFloat(TimelineZoom.clamped(zoom))
        map = TimelineTimeMap(
            start: globalStart,
            end: globalEnd,
            now: now,
            slices: slices.map { slice in
                TimelineTimeMap.Slice(
                    bottomTime: slice.bottomTime,
                    topTime: slice.topTime,
                    breakAbove: slice.breakAbove,
                    minimumHeight: StripCardLayout.minimumHeight(groups: slice.groups),
                )
            },
            anchors: slices.flatMap { $0.groups.map(\.representativeTime) },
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
    /// at most, so a multi-day half-life can't make the future a screen-tall
    /// empty run, and a dose logged days ahead still draws its whole curve.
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

    /// One day's bubble groups, newest first: its doses in time order, each
    /// compound's ingredients collapsed into one bubble, batched where doses
    /// lie within five minutes of each other.
    private static func makeGroups(
        dayEntries: [DoseEntry],
        resolved: TimelineStripBuilder.Resolved,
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
