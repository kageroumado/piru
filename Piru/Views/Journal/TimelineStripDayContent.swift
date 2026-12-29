import SwiftData
import SwiftUI

/// The strip layout of one day: a single full-width canvas (hour gridlines,
/// axis, curves, connectors, the Now line) with the gutter marks, dose dots
/// and the glass bubble column layered over it. The curves get the lane from
/// the axis to 60 % of the width beyond it and run under the bubbles — the
/// eye reconstructs the covered part.
struct TimelineStripDayContent: View {
    let day: TimelineDayLayout
    /// Vertical band of the slice to render, in slice-local coordinates. `nil`
    /// renders the entire slice (`0 ..< day.totalHeight`). Splitting a tall Now
    /// slice into two list rows passes disjoint bands (`0 ..< split.y` and
    /// `split.y ..< day.totalHeight`) so each row sizes strictly to its own
    /// height and draws only its own tiles, preventing overflowing tiles or
    /// duplicated hour rulers across the split.
    var yRange: Range<CGFloat>?
    let onEntryTap: (TimelineDayLayout.CardItem) -> Void
    let onSessionTap: (UUID) -> Void
    /// Shared compound expansion state across split halves of a day slice.
    @Environment(\.timelineCompoundExpansion) private var sharedExpansion
    /// Fallback expansion state when rendered outside a shared host.
    @State private var localExpansion = TimelineCompoundExpansion()

    private var expansion: TimelineCompoundExpansion {
        sharedExpansion ?? localExpansion
    }

    /// The day tag's inset from the slice's top; a break above the slice is
    /// inset enough on its own.
    private static let dayTagTop: CGFloat = 4

    static func dayTagTop(breakAbove: CGFloat) -> CGFloat {
        breakAbove > 0 ? breakAbove : dayTagTop
    }

    /// Slice-local y below which no gutter mark may start: the day tag and
    /// its breathing room.
    static func reservedTop(breakAbove: CGFloat) -> CGFloat {
        dayTagTop(breakAbove: breakAbove) + TimelineGutterLabels.dayTagHeight
    }

    private var band: TimelineStripBand {
        TimelineStripBand(
            start: max(0, yRange?.lowerBound ?? 0),
            end: min(day.totalHeight, yRange?.upperBound ?? day.totalHeight),
            totalHeight: day.totalHeight,
            isSplit: yRange != nil,
        )
    }

    /// A milestone takes the color of the curve it belongs to — the slice's
    /// only series, since milestones draw only while one dose is running.
    private var milestoneColor: Color {
        day.series.first?.color ?? Theme.accent
    }

    var body: some View {
        let band = band
        let isLastBand = band.end >= day.totalHeight
        let expandedChildHeight = TimelineDoseBubble.height(for: .compact)
        // Compute expansion shifts across the whole day slice so both halves of
        // a split day agree on exact bubble and envelope coordinates. Only the
        // bottom band grows its frame to hold overflow, keeping the mid-day
        // split seam continuous with zero gap across the curves.
        let expansionLayout = day.expansionLayout(
            expandedIDs: expansion.expandedIDs,
            childCardHeight: expandedChildHeight,
        )
        let extraBottom: CGFloat = isLastBand
            ? max(0, expansionLayout.expandedTotalHeight(base: day.totalHeight) - day.totalHeight)
            : 0
        GeometryReader { geo in
            let bubbleWidth = TimelineDoseBubble.width(for: day.style.bubbleStyle)
            let columnWidth = bubbleWidth + 2 * TimelineStripBubbleColumn.bubbleInset
            let columnX = geo.size.width - TimelineGutter.edgeInset - columnWidth
            let bubbleLeft = columnX + TimelineStripBubbleColumn.bubbleInset
            let laneWidth = TimelineStripPainter.curveWidth(stripWidth: geo.size.width)

            ZStack(alignment: .topLeading) {
                TimelineStripCanvas(day: day, band: band, bubbleLeft: bubbleLeft, columnX: columnX, milestoneColor: milestoneColor)
                if extraBottom > 0 {
                    // Continue the time axis spine through the extra vertical height
                    // appended at the bottom of the slice by expanded compound rows.
                    Rectangle()
                        .fill(Color.primary.opacity(day.showsLiveEdge || day.isToday ? 0.22 : 0.12))
                        .frame(width: day.showsLiveEdge || day.isToday ? 1 : 0.7, height: extraBottom)
                        .offset(x: TimelineGutter.axisX - 0.5, y: band.height)
                        .allowsHitTesting(false)
                }
                StripNoteMarks(marks: day.noteMarks, band: band, bubbleLeft: bubbleLeft, laneWidth: laneWidth)
                StripMilestoneMarks(
                    milestones: day.milestones,
                    band: band,
                    color: milestoneColor,
                    bubbleLeft: bubbleLeft,
                    laneWidth: laneWidth,
                    trailingEdge: geo.size.width - TimelineGutter.edgeInset,
                )
                StripGutterMarks(day: day, band: band)
                StripDoseDots(dots: day.doseDots, band: band)
                TimelineStripBubbleColumn(
                    day: day,
                    width: columnWidth,
                    band: band,
                    extraBottom: extraBottom,
                    expandedChildHeight: expandedChildHeight,
                    expansionLayout: expansionLayout,
                    expansion: expansion,
                    onEntryTap: onEntryTap,
                    onSessionTap: onSessionTap,
                )
                #if os(Android)
                .environment(\.timelineBubbleWidth, bubbleWidth)
                #endif
                .offset(x: columnX)
            }
        }
        .frame(height: band.height + extraBottom)
        .overlay(alignment: .topLeading) {
            if band.start == 0 {
                TimelineDayHeader(date: day.date, isToday: day.isToday)
                    .padding(.leading, TimelineGutter.edgeInset)
                    .padding(.top, Self.dayTagTop(breakAbove: day.breakAbove))
            }
        }
        .clipped()
        #if os(Android)
            // The strip is a chart: time runs down one axis at its left edge, in every language.
            // Android mirrors a layout by the system language even where the app has no strings
            // for it, which put the bubbles over the curve.
            .environment(\.layoutDirection, .leftToRight)
        #endif
    }
}

/// The vertical band of a day slice one row renders, in slice-local
/// coordinates, and which of the slice's accessibility elements it owns.
struct TimelineStripBand {
    let start: CGFloat
    let end: CGFloat
    let totalHeight: CGFloat
    /// Whether the slice is split across two rows.
    let isSplit: Bool

    var height: CGFloat {
        max(0, end - start)
    }

    /// The slice-local span within `margin` of the band.
    func visible(margin: CGFloat) -> ClosedRange<CGFloat> {
        (start - margin) ... (end + margin)
    }

    /// Whether this band owns the accessibility element anchored at slice-local
    /// `anchorY`. Partitions `[0, totalHeight]` across split rows so every
    /// bubble, `Now` tag, note, milestone, and `Session` footer appears once
    /// in VoiceOver and automated UI inspection.
    func owns(_ anchorY: CGFloat) -> Bool {
        Self.ownsElement(anchorY: anchorY, bandStart: start, bandEnd: end, totalHeight: totalHeight, isSplit: isSplit)
    }

    /// Pure partitioning check for split day slices: maps every `anchorY` in
    /// `[0, totalHeight]` to exactly one band.
    nonisolated static func ownsElement(
        anchorY: CGFloat,
        bandStart: CGFloat,
        bandEnd: CGFloat,
        totalHeight: CGFloat,
        isSplit: Bool,
    ) -> Bool {
        guard isSplit else { return true }
        let isFirstBand = bandStart <= 0
        let isLastBand = bandEnd >= totalHeight
        let afterStart = isFirstBand || anchorY >= bandStart
        let beforeEnd = isLastBand || anchorY < bandEnd
        return afterStart && beforeEnd
    }
}

// MARK: - Gutter marks

/// Dose capsules and the Now tag, each hanging from the strip's leading edge
/// across the axis. Drawn under the dose dots, so a capsule is pinned by the
/// dot in its slot. The hour pills are on the canvas
/// (``TimelineStripPainter``).
private struct StripGutterMarks: View {
    let day: TimelineDayLayout
    let band: TimelineStripBand

    var body: some View {
        let halfMark = TimelineGutterMarkMetrics.singleLineHeight / 2
        let visible = band.visible(margin: halfMark)
        ZStack(alignment: .topLeading) {
            ForEach(day.cardGroups.filter { $0.showsTimeLabel && visible.contains($0.labelY) }) { group in
                if band.owns(group.labelY) || !band.isSplit {
                    TimelineTimeCapsule(date: group.representativeTime)
                        .offset(x: TimelineGutter.edgeInset, y: group.labelY - band.start - halfMark)
                }
            }
            if let y = day.nowY, visible.contains(y), band.owns(y) {
                TimelineNowMark()
                    .offset(x: TimelineGutter.edgeInset, y: y - band.start - halfMark)
            }
            if let wordState = day.wordState, visible.contains(wordState.y), band.owns(wordState.y) {
                TimelineWordStateMark(state: wordState)
                    .offset(x: TimelineGutter.edgeInset, y: wordState.y - band.start - halfMark)
            }
        }
    }
}

/// The one running dose's phase boundaries, each in the lane at the outer
/// edge of the curves. The dot on the curve and the connector to the mark are
/// drawn on the canvas; only the marks are views, so each is one label the
/// reader can actually read at any text size.
private struct StripMilestoneMarks: View {
    let milestones: [TimelineDayLayout.Milestone]
    let band: TimelineStripBand
    let color: Color
    let bubbleLeft: CGFloat
    let laneWidth: CGFloat
    let trailingEdge: CGFloat

    var body: some View {
        let x = TimelineMilestoneLane.markX(axisX: TimelineGutter.axisX, curveWidth: laneWidth)
        let visible = band.visible(margin: TimelineMilestoneLane.markHeight / 2 + 4)
        ForEach(milestones.filter { visible.contains($0.y) && band.owns($0.y) }) { milestone in
            let width = TimelineMilestoneLane.markWidth(
                markX: x, bubbleLeft: bubbleLeft,
                trailingEdge: trailingEdge, clearOfCards: milestone.clearOfCards,
            )
            if width >= TimelineMilestoneLane.minimumMarkWidth {
                TimelineMilestoneMark(milestone: milestone, color: color, width: width)
                    .offset(x: x, y: milestone.y - band.start - TimelineMilestoneLane.markHeight / 2)
            }
        }
    }
}

/// Session notes in the lane, each at its own moment and pushed clear of
/// whatever curve runs past it.
private struct StripNoteMarks: View {
    let marks: [TimelineDayLayout.NoteMark]
    let band: TimelineStripBand
    let bubbleLeft: CGFloat
    let laneWidth: CGFloat
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        let visible = band.visible(margin: TimelineNoteLane.glyphSize / 2 + 4)
        ForEach(marks.filter { visible.contains($0.y) && band.owns($0.y) }) { mark in
            let x = TimelineNoteLane.glyphX(
                axisX: TimelineGutter.axisX,
                curveWidth: laneWidth,
                curveFraction: mark.curveFraction,
                besideCapsule: mark.besideCapsule,
            )
            TimelineNoteMark(
                mark: mark,
                textWidth: TimelineNoteLane.textWidth(glyphX: x, bubbleLeft: bubbleLeft),
            ) {
                guard directory.canEditShown(mark.id) else { return }
                navigator.present(.sessionNoteEditor(sessionID: mark.sessionID, noteID: mark.id))
            }
            .offset(x: x, y: mark.y - band.start - TimelineNoteLane.glyphSize / 2)
        }
    }
}

/// Dose dots on the axis — the primary "something was taken here" mark,
/// drawn above the capsules so a capsule hanging across the axis is pinned by
/// its dot.
private struct StripDoseDots: View {
    let dots: [TimelineDayLayout.DoseDot]
    let band: TimelineStripBand

    private static let cullMargin: CGFloat = TimelineGutterMarkMetrics.singleLineHeight / 2 + 4

    var body: some View {
        let visible = band.visible(margin: Self.cullMargin)
        ForEach(dots.filter { visible.contains($0.y) }) { dot in
            LegendDot(color: dot.color)
                .padding(1.5)
                .background(Theme.background, in: Circle())
                .position(x: TimelineGutter.axisX, y: dot.y - band.start)
                .accessibilityHidden(true)
        }
    }
}
