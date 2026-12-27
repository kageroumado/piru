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
    @Environment(\.appNavigator) private var navigator
    @Environment(\.selectedRecord) private var selectedRecord
    @Environment(\.profileDirectory) private var directory
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    /// The hour pills' text size, which the canvas cannot scale itself.
    @ScaledMetric(relativeTo: .footnote) private var hourMarkFontSize = TimelineGutterFont.primary.size
    /// Shared compound expansion state across split halves of a day slice.
    @Environment(\.timelineCompoundExpansion) private var sharedExpansion
    /// Fallback expansion state when rendered outside a shared host.
    @State private var localExpansion = TimelineCompoundExpansion()

    private var expansion: TimelineCompoundExpansion {
        sharedExpansion ?? localExpansion
    }

    /// Horizontal inset of every bubble within its column, so a session
    /// envelope's edge stays visible around the bubbles it wraps.
    private static let bubbleInset: CGFloat = 6
    /// A curve's full amplitude, as a fraction of the width available beyond
    /// the axis — wider would add precision the model doesn't have.
    private static let maxAmplitudeFraction: CGFloat = 0.38
    /// The day tag's inset from the slice's top; a break above the slice is
    /// inset enough on its own.
    private static let dayTagTop: CGFloat = 4

    static func dayTagTop(breakAbove: CGFloat) -> CGFloat {
        breakAbove > 0 ? breakAbove : dayTagTop
    }

    private var bandStart: CGFloat {
        max(0, yRange?.lowerBound ?? 0)
    }

    private var bandEnd: CGFloat {
        min(day.totalHeight, yRange?.upperBound ?? day.totalHeight)
    }

    private var bandHeight: CGFloat {
        max(0, bandEnd - bandStart)
    }

    /// Whether this band owns the accessibility element anchored at slice-local
    /// `anchorY`. Partitions `[0, totalHeight]` across split rows so every
    /// bubble, `Now` tag, note, milestone, and `Session` footer appears once
    /// in VoiceOver and automated UI inspection.
    private func ownsAccessibility(at anchorY: CGFloat, bandStart: CGFloat, bandEnd: CGFloat) -> Bool {
        Self.bandOwnsElement(
            anchorY: anchorY,
            bandStart: bandStart,
            bandEnd: bandEnd,
            totalHeight: day.totalHeight,
            isSplit: yRange != nil,
        )
    }

    /// Pure partitioning check for split day slices: maps every `anchorY` in
    /// `[0, totalHeight]` to exactly one band.
    nonisolated static func bandOwnsElement(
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

    /// Stable accessibility identifier for a day's session envelope button
    /// (`"timeline.session.YYYY-MM-DD"`, suffixed only when a day carries
    /// multiple envelopes).
    nonisolated static func sessionAccessibilityIdentifier(
        dayDate: Date,
        index: Int,
        calendar: Calendar = .current,
    ) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: dayDate)
        let year = comps.year ?? 0
        let month = comps.month ?? 0
        let day = comps.day ?? 0
        let dayKey = String(format: "%04d-%02d-%02d", year, month, day)
        return index == 0 ? "timeline.session.\(dayKey)" : "timeline.session.\(dayKey).\(index + 1)"
    }

    var body: some View {
        let start = bandStart
        let end = bandEnd
        let isLastBand = end >= day.totalHeight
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
            let columnWidth = bubbleWidth + 2 * Self.bubbleInset
            let columnX = geo.size.width - TimelineGutter.edgeInset - columnWidth
            let bubbleLeft = columnX + Self.bubbleInset

            ZStack(alignment: .topLeading) {
                strip(bubbleLeft: bubbleLeft, columnX: columnX, bandStart: start, bandEnd: end)
                if extraBottom > 0 {
                    // Continue the time axis spine through the extra vertical height
                    // appended at the bottom of the slice by expanded compound rows.
                    Rectangle()
                        .fill(Color.primary.opacity(day.showsLiveEdge || day.isToday ? 0.22 : 0.12))
                        .frame(width: day.showsLiveEdge || day.isToday ? 1 : 0.7, height: extraBottom)
                        .offset(x: TimelineGutter.axisX - 0.5, y: bandHeight)
                        .allowsHitTesting(false)
                }
                noteMarks(
                    bubbleLeft: bubbleLeft,
                    laneWidth: max(0, Self.maxAmplitudeFraction * (geo.size.width - TimelineGutter.axisX)),
                    bandStart: start,
                    bandEnd: end,
                )
                milestoneMarks(
                    bubbleLeft: bubbleLeft,
                    laneWidth: max(0, Self.maxAmplitudeFraction * (geo.size.width - TimelineGutter.axisX)),
                    trailingEdge: geo.size.width - TimelineGutter.edgeInset,
                    bandStart: start,
                    bandEnd: end,
                )
                gutterMarks(bandStart: start, bandEnd: end)
                doseDots(bandStart: start, bandEnd: end)
                bubbleColumn(
                    width: columnWidth,
                    bandStart: start,
                    bandEnd: end,
                    extraBottom: extraBottom,
                    expandedChildHeight: expandedChildHeight,
                    expansionLayout: expansionLayout,
                )
                #if os(Android)
                .environment(\.timelineBubbleWidth, bubbleWidth)
                #endif
                .offset(x: columnX)
            }
        }
        .frame(height: bandHeight + extraBottom)
        .overlay(alignment: .topLeading) {
            if start == 0 {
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

    /// Slice-local y below which no gutter mark may start: the day tag and
    /// its breathing room.
    static func reservedTop(breakAbove: CGFloat) -> CGFloat {
        dayTagTop(breakAbove: breakAbove) + TimelineGutterLabels.dayTagHeight
    }

    // MARK: Gutter marks

    private static let markCullMargin: CGFloat = TimelineGutterMarkMetrics.singleLineHeight / 2 + 4
    private static let bubbleCullMargin: CGFloat = 16

    /// Dose capsules and the Now tag, each hanging from the strip's leading
    /// edge across the axis. Drawn under the dose dots, so a capsule is pinned
    /// by the dot in its slot. The hour pills are on the canvas
    /// (``drawHourMarks(in:visibleY:)``).
    private func gutterMarks(bandStart: CGFloat, bandEnd: CGFloat) -> some View {
        let halfMark = TimelineGutterMarkMetrics.singleLineHeight / 2
        let visible = (bandStart - halfMark) ... (bandEnd + halfMark)
        return ZStack(alignment: .topLeading) {
            ForEach(day.cardGroups.filter { $0.showsTimeLabel && visible.contains($0.labelY) }) { group in
                let owns = ownsAccessibility(at: group.labelY, bandStart: bandStart, bandEnd: bandEnd)
                if owns || yRange == nil {
                    TimelineTimeCapsule(date: group.representativeTime)
                        .offset(x: TimelineGutter.edgeInset, y: group.labelY - bandStart - halfMark)
                }
            }
            if let y = day.nowY, visible.contains(y), ownsAccessibility(at: y, bandStart: bandStart, bandEnd: bandEnd) {
                TimelineNowMark()
                    .offset(x: TimelineGutter.edgeInset, y: y - bandStart - halfMark)
            }
            if let wordState = day.wordState, visible.contains(wordState.y),
               ownsAccessibility(at: wordState.y, bandStart: bandStart, bandEnd: bandEnd) {
                TimelineWordStateMark(state: wordState)
                    .offset(x: TimelineGutter.edgeInset, y: wordState.y - bandStart - halfMark)
            }
        }
    }

    /// The one running dose's phase boundaries, each in the lane at the outer
    /// edge of the curves. The dot on the curve and the connector to the mark
    /// are drawn on the canvas; only the marks are views, so each is one label
    /// the reader can actually read at any text size.
    private func milestoneMarks(
        bubbleLeft: CGFloat,
        laneWidth: CGFloat,
        trailingEdge: CGFloat,
        bandStart: CGFloat,
        bandEnd: CGFloat,
    ) -> some View {
        let x = TimelineMilestoneLane.markX(axisX: TimelineGutter.axisX, curveWidth: laneWidth)
        let margin = TimelineMilestoneLane.markHeight / 2 + 4
        let visible = (bandStart - margin) ... (bandEnd + margin)
        return ForEach(day.milestones.filter { visible.contains($0.y) && ownsAccessibility(at: $0.y, bandStart: bandStart, bandEnd: bandEnd) }) { milestone in
            let width = TimelineMilestoneLane.markWidth(
                markX: x, bubbleLeft: bubbleLeft,
                trailingEdge: trailingEdge, clearOfCards: milestone.clearOfCards,
            )
            if width >= TimelineMilestoneLane.minimumMarkWidth {
                TimelineMilestoneMark(milestone: milestone, color: milestoneColor, width: width)
                    .offset(x: x, y: milestone.y - bandStart - TimelineMilestoneLane.markHeight / 2)
            }
        }
    }

    /// A milestone takes the color of the curve it belongs to — the slice's
    /// only series, since milestones draw only while one dose is running.
    private var milestoneColor: Color {
        day.series.first?.color ?? Theme.accent
    }

    /// Session notes in the lane, each at its own moment and pushed clear of
    /// whatever curve runs past it.
    private func noteMarks(
        bubbleLeft: CGFloat,
        laneWidth: CGFloat,
        bandStart: CGFloat,
        bandEnd: CGFloat,
    ) -> some View {
        let margin = TimelineNoteLane.glyphSize / 2 + 4
        let visible = (bandStart - margin) ... (bandEnd + margin)
        return ForEach(day.noteMarks.filter { visible.contains($0.y) && ownsAccessibility(at: $0.y, bandStart: bandStart, bandEnd: bandEnd) }) { mark in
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
            .offset(x: x, y: mark.y - bandStart - TimelineNoteLane.glyphSize / 2)
        }
    }

    /// Dose dots on the axis — the primary "something was taken here" mark,
    /// drawn above the capsules so a capsule hanging across the axis is
    /// pinned by its dot.
    private func doseDots(bandStart: CGFloat, bandEnd: CGFloat) -> some View {
        let visible = (bandStart - Self.markCullMargin) ... (bandEnd + Self.markCullMargin)
        return ForEach(day.doseDots.filter { visible.contains($0.y) }) { dot in
            LegendDot(color: dot.color)
                .padding(1.5)
                .background(Theme.background, in: Circle())
                .position(x: TimelineGutter.axisX, y: dot.y - bandStart)
                .accessibilityHidden(true)
        }
    }

    // MARK: Bubble column

    private struct PositionedItem: Identifiable {
        let item: TimelineDayLayout.CardItem
        let topY: CGFloat
        let height: CGFloat
        let ingredients: [(item: TimelineDayLayout.CardItem, topY: CGFloat, height: CGFloat)]

        var id: UUID {
            item.id
        }

        var midY: CGFloat {
            topY + height / 2
        }

        var bottomY: CGFloat {
            topY + height
        }
    }

    private func positionedItems(
        in group: TimelineDayLayout.CardGroup,
        shiftedTop: CGFloat,
        expandedChildHeight: CGFloat,
    ) -> [PositionedItem] {
        var cursorY = shiftedTop
        var result: [PositionedItem] = []
        result.reserveCapacity(group.visibleItems.count)
        for item in group.visibleItems {
            let itemTop = cursorY
            cursorY += group.cardHeight + TimelineDayLayout.cardSpacing
            var ingredients: [(item: TimelineDayLayout.CardItem, topY: CGFloat, height: CGFloat)] = []
            if item.isCompound, expansion.isExpanded(item.id) {
                for ingredient in item.compoundIngredients {
                    let ingTop = cursorY
                    ingredients.append((ingredient, ingTop, expandedChildHeight))
                    cursorY += expandedChildHeight + TimelineDayLayout.cardSpacing
                }
            }
            result.append(PositionedItem(item: item, topY: itemTop, height: group.cardHeight, ingredients: ingredients))
        }
        return result
    }

    private func bubbleColumn(
        width: CGFloat,
        bandStart: CGFloat,
        bandEnd: CGFloat,
        extraBottom: CGFloat,
        expandedChildHeight: CGFloat,
        expansionLayout: TimelineDayLayout.ExpansionLayout,
    ) -> some View {
        let visibleBandEnd = bandEnd + extraBottom
        let minY = bandStart - Self.bubbleCullMargin
        let maxY = visibleBandEnd + Self.bubbleCullMargin
        let indexedEnvelopes = Array(day.envelopes.enumerated()).filter { _, envelope in
            let adjusted = expansionLayout.envelopeBounds[envelope.id]
            let yStart = adjusted?.yStart ?? envelope.yStart
            let yEnd = adjusted?.yEnd ?? envelope.yEnd
            return yEnd >= minY && yStart <= maxY
        }
        let visibleGroups = day.cardGroups.filter { group in
            let shift = expansionLayout.groupOffsets[group.id] ?? 0
            let extra = expansionLayout.groupExtras[group.id] ?? 0
            let shiftedTop = group.topY + shift
            let shiftedBottom = group.bottomY + shift + extra
            return shiftedBottom >= minY && shiftedTop <= maxY
        }
        return ZStack(alignment: .topLeading) {
            ForEach(indexedEnvelopes, id: \.element.id) { index, envelope in
                let adjusted = expansionLayout.envelopeBounds[envelope.id]
                let yStart = adjusted?.yStart ?? envelope.yStart
                let yEnd = adjusted?.yEnd ?? envelope.yEnd
                let footerAnchorY = yEnd - TimelineDayLayout.envelopeFooterHeight / 2
                let ownsEnvelope = ownsAccessibility(at: footerAnchorY, bandStart: bandStart, bandEnd: bandEnd)
                let isSelected = selectedRecord == .session(id: envelope.id)
                let envelopeY = yStart - bandStart
                if ownsEnvelope {
                    SessionEnvelopeButton(
                        sessionID: envelope.id,
                        hiddenDoseCount: envelope.hiddenDoseCount,
                        isSelected: isSelected,
                        accessibilityIdentifier: Self.sessionAccessibilityIdentifier(dayDate: day.date, index: index),
                    ) { onSessionTap(envelope.id) }
                        .frame(width: width, height: yEnd - yStart)
                        .padding(.top, max(0, envelopeY))
                        .offset(y: min(0, envelopeY))
                } else {
                    // Non-owning half of a split day slice draws only the frosted
                    // envelope surface up to the cut line, with no duplicate
                    // Button or "Session" label in the accessibility tree.
                    SessionEnvelopeBackdrop(isSelected: isSelected)
                        .frame(width: width, height: yEnd - yStart)
                        .padding(.top, max(0, envelopeY))
                        .offset(y: min(0, envelopeY))
                }
            }

            // Zero spacing: stacked bubbles sit 8 pt apart, and a partial glass
            // merge between neighbors reads as a smear, so they never blend.
            GlassEffectContainer(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ForEach(visibleGroups) { group in
                        let groupShift = expansionLayout.groupOffsets[group.id] ?? 0
                        let shiftedTop = group.topY + groupShift
                        let positioned = positionedItems(
                            in: group,
                            shiftedTop: shiftedTop,
                            expandedChildHeight: expandedChildHeight,
                        )
                        ForEach(positioned) { entry in
                            let item = entry.item
                            let ownsItem = ownsAccessibility(at: entry.midY, bandStart: bandStart, bandEnd: bandEnd)
                            let intersectsBand = entry.bottomY > bandStart && entry.topY < visibleBandEnd
                            let itemY = entry.topY - bandStart
                            if item.isCompound {
                                let isExpanded = expansion.isExpanded(item.id)
                                if ownsItem || intersectsBand {
                                    TimelineCompoundBubble(
                                        item: item,
                                        style: day.style.bubbleStyle,
                                        isExpanded: isExpanded,
                                        rendersInteractive: ownsItem,
                                    ) {
                                        withAnimation(.snappy) { expansion.toggle(item.id) }
                                    }
                                    .padding(.horizontal, Self.bubbleInset)
                                    .padding(.top, max(0, itemY))
                                    .offset(y: min(0, itemY))
                                }
                                if isExpanded {
                                    ForEach(entry.ingredients, id: \.item.id) { ingredient in
                                        let ingMidY = ingredient.topY + ingredient.height / 2
                                        let ownsIngredient = ownsAccessibility(at: ingMidY, bandStart: bandStart, bandEnd: bandEnd)
                                        let ingIntersectsBand = (ingredient.topY + ingredient.height) > bandStart && ingredient.topY < visibleBandEnd
                                        let ingY = ingredient.topY - bandStart
                                        if ownsIngredient || ingIntersectsBand {
                                            TimelineDoseBubble(
                                                item: ingredient.item,
                                                style: .compact,
                                                pkMode: day.style.pkMode,
                                                sharedSessionID: nil,
                                                rendersInteractive: ownsIngredient,
                                            ) {
                                                onEntryTap(ingredient.item)
                                            }
                                            .padding(.leading, Spacing.md)
                                            .padding(.horizontal, Self.bubbleInset)
                                            .padding(.top, max(0, ingY))
                                            .offset(y: min(0, ingY))
                                        }
                                    }
                                }
                            } else if ownsItem || intersectsBand {
                                TimelineDoseBubble(
                                    item: item,
                                    style: day.style.bubbleStyle,
                                    pkMode: day.style.pkMode,
                                    sharedSessionID: group.sessionOpenedByBubble,
                                    rendersInteractive: ownsItem,
                                ) {
                                    if let sessionID = group.sessionOpenedByBubble {
                                        onSessionTap(sessionID)
                                    } else {
                                        onEntryTap(item)
                                    }
                                }
                                .padding(.horizontal, Self.bubbleInset)
                                .padding(.top, max(0, itemY))
                                .offset(y: min(0, itemY))
                            }
                        }
                    }
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: The strip canvas

    /// Height of one canvas tile. A slice at high zoom with compression off
    /// runs many thousands of points tall, and one full-width canvas that
    /// tall exceeds what Core Animation rasterizes — it silently draws
    /// nothing. Tiles stack in a `VStack(spacing: 0)` and clip strictly to
    /// their own band so two tiles can never overlap or interleave hour marks.
    nonisolated static let tileHeight: CGFloat = 1_024
    /// How far past its own edges a tile draws the repeated marks (gridlines,
    /// chevrons), so a mark straddling two tiles is drawn by both.
    private static let tileOverdraw: CGFloat = 16

    /// One contiguous vertical canvas tile within a slice or split band.
    nonisolated struct TileBand: Equatable, Hashable {
        let sliceY: CGFloat
        let height: CGFloat
    }

    /// Partitions `[yRange.lowerBound, yRange.upperBound)` (or `0 ..< totalHeight`)
    /// into contiguous, non-overlapping tiles of height at most `tileHeight`.
    nonisolated static func tileBands(
        totalHeight: CGFloat,
        yRange: Range<CGFloat>? = nil,
        tileHeight: CGFloat = Self.tileHeight,
    ) -> [TileBand] {
        let start = max(0, yRange?.lowerBound ?? 0)
        let end = min(totalHeight, yRange?.upperBound ?? totalHeight)
        guard end > start, tileHeight > 0 else { return [] }
        var bands: [TileBand] = []
        var y = start
        while y < end {
            let h = min(tileHeight, end - y)
            bands.append(TileBand(sliceY: y, height: h))
            y += h
        }
        return bands
    }

    private func strip(bubbleLeft: CGFloat, columnX: CGFloat, bandStart: CGFloat, bandEnd: CGFloat) -> some View {
        let bands = Self.tileBands(totalHeight: day.totalHeight, yRange: bandStart ..< bandEnd)
        return VStack(spacing: 0) {
            ForEach(bands, id: \.sliceY) { band in
                Canvas { context, size in
                    context.clip(to: Path(CGRect(origin: .zero, size: size)))
                    context.translateBy(x: 0, y: -band.sliceY)
                    drawStrip(
                        in: &context,
                        size: CGSize(width: size.width, height: day.totalHeight),
                        visibleY: (band.sliceY - Self.tileOverdraw) ... (band.sliceY + band.height + Self.tileOverdraw),
                        bubbleLeft: bubbleLeft,
                        columnX: columnX,
                    )
                }
                .frame(height: band.height)
            }
        }
    }

    /// Gridlines end this far before the bubbles' left edge.
    private static let gridlineInset: CGFloat = 12
    /// A curve's fill fades to nothing this far right of its peak.
    private static let fillFadeOverrun: CGFloat = 40
    /// Stroke width of a solid curve.
    private static let curveLineWidth: CGFloat = 1.5
    /// A dotted curve (a substance with no dose ladder): round dots this
    /// wide, centers this far apart along the line.
    private static let dottedCurveDotSize: CGFloat = 2.2
    private static let dottedCurveSpacing: CGFloat = 5

    /// Draws the slice into one tile. `visibleY` is the tile's span (plus
    /// overdraw) in slice coordinates: the repeated marks are drawn only there,
    /// so a tall slice costs each tile its own marks, never the whole slice's.
    private func drawStrip(
        in context: inout GraphicsContext,
        size: CGSize,
        visibleY: ClosedRange<CGFloat>,
        bubbleLeft: CGFloat,
        columnX: CGFloat,
    ) {
        let mapHeight = day.mapHeight
        guard mapHeight > 0 else { return }

        let axisX = TimelineGutter.axisX
        let curveWidth = max(0, Self.maxAmplitudeFraction * (size.width - axisX))

        // Nothing draws in the break: the skipped days are an empty run.
        if day.breakAbove > 0 {
            context.clip(to: Path(CGRect(x: 0, y: day.breakAbove, width: size.width, height: size.height - day.breakAbove)))
        }

        // Hour gridlines across the strip, stopping short of the bubbles where
        // a card stands at that hour and running to the trailing edge where
        // none does; in a compressed gap they bunch together beside the axis
        // break.
        let cardGridlineEnd = max(axisX, bubbleLeft - Self.gridlineInset)
        let openGridlineEnd = max(axisX, size.width - TimelineGutter.edgeInset)
        for tick in day.hourTicks where visibleY.contains(tick.y) {
            let inset = Self.gridlineInset
            let besideCard = day.cardGroups.contains { $0.topY - inset < tick.y && $0.bottomY + inset > tick.y }
                || day.envelopes.contains { $0.yStart - inset < tick.y && $0.yEnd + inset > tick.y }
            var line = Path()
            line.move(to: CGPoint(x: axisX, y: tick.y))
            line.addLine(to: CGPoint(x: besideCard ? cardGridlineEnd : openGridlineEnd, y: tick.y))
            context.stroke(line, with: .color(Color.primary.opacity(0.06)), lineWidth: 0.5)
        }

        drawAxis(in: &context, size: size, axisX: axisX)
        drawConsumptionSpans(in: &context, axisX: axisX, visibleY: visibleY)
        drawHeartRate(in: &context, axisX: axisX, laneWidth: curveWidth)

        // Per-substance curves, as wide as the dose is strong (see
        // `TimelineStripBuilder.curveSeries`). The fill fades from the axis
        // toward the peak so the lane stays airy under the bubbles.
        for series in day.series {
            guard series.points.count > 1 else { continue }
            let peakX = axisX + curveWidth * CGFloat(series.points.map(\.v).max() ?? 0)

            var fill = Path()
            fill.move(to: CGPoint(x: axisX, y: series.points[0].y))
            for p in series.points {
                fill.addLine(to: CGPoint(x: axisX + curveWidth * CGFloat(p.v), y: p.y))
            }
            fill.addLine(to: CGPoint(x: axisX, y: series.points[series.points.count - 1].y))
            fill.closeSubpath()
            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [series.color.opacity(Theme.Opacity.tintActive), series.color.opacity(0)]),
                    startPoint: CGPoint(x: axisX, y: 0),
                    endPoint: CGPoint(x: peakX + Self.fillFadeOverrun, y: 0),
                ),
            )

            strokeCurve(
                in: &context,
                series: series,
                palette: TimelineCurvePalette(base: series.color, environment: context.environment),
                axisX: axisX,
                curveWidth: curveWidth,
            )
        }

        drawMilestones(
            in: &context, axisX: axisX, curveWidth: curveWidth,
            bubbleLeft: bubbleLeft, trailingEdge: size.width - TimelineGutter.edgeInset,
        )
        drawConnectors(in: &context, axisX: axisX, bubbleLeft: bubbleLeft)
        if differentiateWithoutColor {
            drawCurveLabels(
                in: &context, axisX: axisX, curveWidth: curveWidth,
                bubbleLeft: bubbleLeft, trailingEdge: size.width - TimelineGutter.edgeInset,
            )
        }

        if let y = day.nowY {
            var nowLine = Path()
            nowLine.move(to: CGPoint(x: axisX, y: y))
            nowLine.addLine(to: CGPoint(x: max(axisX, columnX), y: y))
            context.stroke(nowLine, with: .color(Theme.accent.opacity(0.65)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }

        // Only the strip's very top edge cuts curves mid-flight — fade
        // them into the background there. Day boundaries fade nothing;
        // the strip continues.
        // Erased (destination-out), never painted: a skin's backdrop behind
        // the strip is a gradient, so a band of the flat background color
        // would read as a darker stripe across the top.
        if day.showsLiveEdge {
            let fadeHeight: CGFloat = 28
            context.blendMode = .destinationOut
            context.fill(
                Path(CGRect(x: 0, y: 0, width: size.width, height: fadeHeight)),
                with: .linearGradient(
                    Gradient(colors: [.black, .black.opacity(0)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: fadeHeight),
                ),
            )
            context.blendMode = .normal
        }

        drawHourMarks(in: &context, visibleY: visibleY)
    }

    /// The hour pills, last: opaque, each covers the axis, the gridline and
    /// the curves it hangs across, and the live edge's fade leaves it whole.
    private func drawHourMarks(in context: inout GraphicsContext, visibleY: ClosedRange<CGFloat>) {
        let fontSize = min(hourMarkFontSize, TimelineGutterFont.primary.maximumSize)
        for tick in day.hourTicks where visibleY.contains(tick.y) {
            guard let label = tick.label else { continue }
            TimelineHourMark.draw(label, atY: tick.y, fontSize: fontSize, in: &context)
        }
    }

    /// A milestone's dot on the curve, and the hairline rung out to its mark
    /// in the lane. The rung fades toward the mark so the dot — the moment
    /// itself — stays the darker end.
    private func drawMilestones(
        in context: inout GraphicsContext,
        axisX: CGFloat,
        curveWidth: CGFloat,
        bubbleLeft: CGFloat,
        trailingEdge: CGFloat,
    ) {
        let markX = TimelineMilestoneLane.markX(axisX: axisX, curveWidth: curveWidth)
        let color = milestoneColor
        for milestone in day.milestones where TimelineMilestoneLane.fits(
            markX: markX, bubbleLeft: bubbleLeft,
            trailingEdge: trailingEdge, clearOfCards: milestone.clearOfCards,
        ) {
            let dotX = axisX + curveWidth * CGFloat(milestone.curveFraction)
            var rung = Path()
            rung.move(to: CGPoint(x: dotX, y: milestone.y))
            rung.addLine(to: CGPoint(x: markX, y: milestone.y))
            context.stroke(
                rung,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.45), color.opacity(0.12)]),
                    startPoint: CGPoint(x: dotX, y: 0),
                    endPoint: CGPoint(x: markX, y: 0),
                ),
                lineWidth: 1,
            )
            let r = TimelineMilestoneLane.dotRadius
            context.fill(
                Path(ellipseIn: CGRect(x: dotX - r, y: milestone.y - r, width: r * 2, height: r * 2)),
                with: .color(color),
            )
        }
    }

    /// Gap between a curve's peak and its name label.
    private static let curveLabelGap: CGFloat = 4
    private static let curveLabelPadding: CGFloat = 3

    /// Each curve's substance name at its peak, on a background plate — the
    /// Differentiate Without Color reading of a lane where overlapping curves
    /// are otherwise told apart by hue alone. A label sits right of the peak,
    /// running on past the bubbles' edge where no bubble stands at its height;
    /// beside a bubble it slides left to end at the bubble's edge, over the
    /// curve's own fill rather than into the hour gutter. It steps down past
    /// any label already placed.
    private func drawCurveLabels(
        in context: inout GraphicsContext,
        axisX: CGFloat,
        curveWidth: CGFloat,
        bubbleLeft: CGFloat,
        trailingEdge: CGFloat,
    ) {
        var placed: [CGRect] = []
        let plate = Color.platformSystemBackground.opacity(0.85)
        for series in day.series where !series.label.isEmpty {
            guard let peak = series.labelPeak else { continue }
            let text = context.resolve(
                Text(verbatim: series.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.primary),
            )
            let size = text.measure(in: CGSize(width: max(0, bubbleLeft - axisX), height: .infinity))
            let pad = Self.curveLabelPadding
            let width = size.width + pad * 2
            let height = size.height + pad * 2
            // Inside the slice: the row ends at its edge, and a plate running
            // over it would be cut in two by the next day's row.
            let y = min(max(peak.y - height / 2, 0), day.totalHeight - height)
            let besideBubble = day.cardGroups.contains { $0.topY < y + height && $0.bottomY > y }
            let limit = besideBubble ? bubbleLeft - Self.curveLabelGap : trailingEdge
            let rightX = axisX + curveWidth * CGFloat(peak.v) + Self.curveLabelGap
            let x = max(axisX + Self.curveLabelGap, min(rightX, limit - width))
            var rect = CGRect(x: x, y: y, width: width, height: height)
            while let clash = placed.first(where: { $0.intersects(rect) }) {
                rect.origin.y = clash.maxY + 1
            }
            placed.append(rect)
            context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(plate))
            context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(series.color), lineWidth: 1)
            context.draw(text, in: rect.insetBy(dx: pad, dy: pad))
        }
    }

    /// Opacity of a curve's stroke.
    private static let curveStrokeOpacity = 0.75

    /// The heart-rate trace's share of the curve lane.
    private static let heartRateLaneFraction: CGFloat = 0.5

    /// Heart rate as a thin second trace in the lane — texture under the
    /// curves, never a chart: no labels, no fill, and it draws only where
    /// enough was recorded to make a line.
    private func drawHeartRate(in context: inout GraphicsContext, axisX: CGFloat, laneWidth: CGFloat) {
        guard day.heartRate.count > 1 else { return }
        let width = laneWidth * Self.heartRateLaneFraction
        var path = Path()
        for (i, point) in day.heartRate.enumerated() {
            let pt = CGPoint(x: axisX + width * CGFloat(point.v), y: point.y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(
            path,
            with: .color(Color.secondary.opacity(0.35)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round),
        )
    }

    /// One curve's stroke, split at its phase boundaries: each run of points
    /// in one phase is stroked in that phase's color and blends into the next
    /// run's color over the last tenth of its length, so the arc reads as a
    /// shift along the line rather than a stack of bands.
    private func strokeCurve(
        in context: inout GraphicsContext,
        series: TimelineDayLayout.CurveSeries,
        palette: TimelineCurvePalette,
        axisX: CGFloat,
        curveWidth: CGFloat,
    ) {
        let points = series.points.map { CGPoint(x: axisX + curveWidth * CGFloat($0.v), y: $0.y) }
        let segments = TimelineCurveSegment.segments(of: series.points.map(\.phase))
        // Arc length walked so far, so a dotted curve's dots keep one even
        // spacing across the phase segments instead of restarting at each.
        var travelled: CGFloat = 0

        for (index, segment) in segments.enumerated() {
            guard segment.range.count > 1 else { continue }
            var path = Path()
            path.move(to: points[segment.range.lowerBound])
            var length: CGFloat = 0
            for i in segment.range.dropFirst() {
                path.addLine(to: points[i])
                length += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            }
            let style = series.isUnscaled
                ? StrokeStyle(
                    lineWidth: Self.dottedCurveDotSize,
                    lineCap: .round,
                    dash: [0, Self.dottedCurveSpacing],
                    dashPhase: travelled,
                )
                : StrokeStyle(lineWidth: Self.curveLineWidth, lineCap: .round, lineJoin: .round)
            travelled += length

            let color = palette.color(for: segment.phase).opacity(Self.curveStrokeOpacity)
            let next = segments.count > index + 1 ? segments[index + 1].phase : segment.phase
            let shading: GraphicsContext.Shading
            if next == segment.phase {
                shading = .color(color)
            } else {
                let blended = palette.color(for: next).opacity(Self.curveStrokeOpacity)
                shading = .linearGradient(
                    Gradient(stops: [
                        .init(color: color, location: 0),
                        .init(color: color, location: 1 - TimelineCurvePalette.transitionFraction),
                        .init(color: blended, location: 1),
                    ]),
                    startPoint: CGPoint(x: 0, y: points[segment.range.lowerBound].y),
                    endPoint: CGPoint(x: 0, y: points[segment.range.upperBound].y),
                )
            }
            context.stroke(path, with: shading, style: style)
        }
    }

    /// Consumption-window bars on the vertical axis for doses taken over
    /// time: a rounded pill spanning `[endY, y]` with a small end-cap dot at
    /// `endY`, while the start ``doseDots`` circle anchors the bottom edge.
    /// Bar, cap and start dot share the axis as their center line.
    private func drawConsumptionSpans(in context: inout GraphicsContext, axisX: CGFloat, visibleY: ClosedRange<CGFloat>) {
        let barWidth: CGFloat = 3.5
        let barX = axisX - barWidth / 2
        let capRadius: CGFloat = 2.5
        for dot in day.doseDots {
            guard let endY = dot.endY, dot.y - endY >= 2 else { continue }
            guard dot.y >= visibleY.lowerBound, endY <= visibleY.upperBound else { continue }
            let rect = CGRect(x: barX, y: endY, width: barWidth, height: dot.y - endY)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(dot.color.opacity(0.6)))
            let capX = barX + barWidth / 2
            let cap = CGRect(x: capX - capRadius, y: endY - capRadius, width: capRadius * 2, height: capRadius * 2)
            context.fill(Path(ellipseIn: cap), with: .color(dot.color.opacity(0.95)))
        }
    }

    /// Connectors from each dose's position on the axis to its bubble's left
    /// edge: a gentle S-curve (control points at 40 % and 60 % of the run, on
    /// the dot's y and the bubble's y) that fades out by the midpoint, so the
    /// dot side says which bubble is whose and the bubble side stays clean.
    private func drawConnectors(in context: inout GraphicsContext, axisX: CGFloat, bubbleLeft: CGFloat) {
        let run = bubbleLeft - axisX
        guard run > 0 else { return }
        for connector in day.connectors {
            var path = Path()
            path.move(to: CGPoint(x: axisX, y: connector.fromY))
            path.addCurve(
                to: CGPoint(x: bubbleLeft, y: connector.toY),
                control1: CGPoint(x: axisX + run * 0.4, y: connector.fromY),
                control2: CGPoint(x: axisX + run * 0.6, y: connector.toY),
            )
            context.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: [connector.color.opacity(0.5), connector.color.opacity(0.12)]),
                    startPoint: CGPoint(x: axisX, y: 0),
                    endPoint: CGPoint(x: bubbleLeft, y: 0),
                ),
                lineWidth: 1,
            )
        }
    }

    /// Length of the axis fade into a break below the slice.
    private static let axisFadeLength: CGFloat = 40
    /// Half the gap the axis leaves at a compressed stretch.
    private static let axisBreakHalfGap: CGFloat = 3

    /// The time axis, running the slice below any break at its top (bubbles
    /// can spill past the mapped span; the axis keeps going so the strip
    /// reads as unbroken). The newest slice carries an arrowhead at the top —
    /// the axis runs past "now" to where the active doses wind down, and the
    /// arrow says it keeps going up from there. Above a break the axis fades
    /// to transparent, so skipped days read as a gap rather than a line. The
    /// hour marks along it already say which way time runs, so the axis
    /// carries no direction marks of its own.
    private func drawAxis(in context: inout GraphicsContext, size: CGSize, axisX: CGFloat) {
        let axisTop: CGFloat = day.breakAbove + (day.showsLiveEdge ? 16 : 0)
        // The live stretch, the newest slice and today's under it, draws heavier.
        let isLive = day.showsLiveEdge || day.isToday
        let axisColor = Color.primary.opacity(isLive ? 0.22 : 0.12)
        // The axis breaks at each compressed stretch: a gap between two short
        // slanted strokes, the chart convention for "time is cut here".
        let breaks = day.compressionMarks.filter { $0 > axisTop + Self.axisBreakHalfGap }.sorted()
        var axisLine = Path()
        var segmentTop = axisTop
        for y in breaks {
            axisLine.move(to: CGPoint(x: axisX, y: segmentTop))
            axisLine.addLine(to: CGPoint(x: axisX, y: y - Self.axisBreakHalfGap))
            segmentTop = y + Self.axisBreakHalfGap
        }
        axisLine.move(to: CGPoint(x: axisX, y: segmentTop))
        axisLine.addLine(to: CGPoint(x: axisX, y: size.height))
        let shading: GraphicsContext.Shading = if day.fadesAxisBelow, size.height > axisTop + Self.axisFadeLength {
            .linearGradient(
                Gradient(stops: [
                    .init(color: axisColor, location: 0),
                    .init(color: axisColor, location: 1 - Self.axisFadeLength / (size.height - axisTop)),
                    .init(color: axisColor.opacity(0), location: 1),
                ]),
                startPoint: CGPoint(x: axisX, y: axisTop),
                endPoint: CGPoint(x: axisX, y: size.height),
            )
        } else {
            .color(axisColor)
        }
        context.stroke(axisLine, with: shading, lineWidth: isLive ? 1 : 0.7)
        var breakMarks = Path()
        for y in breaks {
            for edge in [y - Self.axisBreakHalfGap, y + Self.axisBreakHalfGap] {
                breakMarks.move(to: CGPoint(x: axisX - 4, y: edge + 1.5))
                breakMarks.addLine(to: CGPoint(x: axisX + 4, y: edge - 1.5))
            }
        }
        context.stroke(breakMarks, with: .color(Color.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        if day.showsLiveEdge {
            var arrow = Path()
            arrow.move(to: CGPoint(x: axisX - 4.5, y: axisTop + 6))
            arrow.addLine(to: CGPoint(x: axisX, y: axisTop - 2))
            arrow.addLine(to: CGPoint(x: axisX + 4.5, y: axisTop + 6))
            context.stroke(arrow, with: .color(Color.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Session envelope

/// Decorative-only envelope surface used in the non-owning half of a split Now
/// slice so the frosted frame continues across the seam without emitting a
/// duplicate `Session` button in the accessibility tree.
struct SessionEnvelopeBackdrop: View {
    var isSelected = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SessionEnvelopeButton.surface(colorScheme: colorScheme)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: SessionEnvelopeButton.cornerRadius)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The tappable tray a session's bubbles sit in — a frosted material with a
/// hairline and the same top highlight the bubbles carry, one step quieter,
/// with a "Session ›" footer that opens the session. When the strip had no
/// room for every bubble, the footer also counts the doses it stands in for.
/// Material rather than glass: the bubbles are glass already, and glass
/// stacked on glass smears.
struct SessionEnvelopeButton: View {
    /// The session it opens; its footer marks who else was in it.
    var sessionID: UUID?
    var hiddenDoseCount = 0
    var isSelected = false
    var accessibilityIdentifier: String?
    let onTap: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    static let cornerRadius: CGFloat = 16

    /// The envelope is chrome, not graph: under glass it is the timeline's
    /// frosted frame; an edged skin draws it as one of its cards (solid,
    /// stroked, hard shadow).
    @ViewBuilder
    static func surface(colorScheme: ColorScheme) -> some View {
        switch SkinStore.shared.current.surface {
        case .glass:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(0.015))
                }
                .overlay {
                    #if os(Android)
                        // Compose paints a gradient stroke on the GPU, and a mask
                        // there is two offscreen buffers the size of the envelope.
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                TimelineGlass.edgeHighlight(colorScheme: colorScheme, floor: Color.primary.opacity(0.06)),
                                lineWidth: 0.5,
                            )
                    #else
                        // The gradient as its own layer under a hairline mask, never
                        // as the stroke's paint: a gradient-painted shape is
                        // rasterized on the main thread across its whole bounding
                        // box, which for an envelope is ~25 ms the frame it scrolls in.
                        TimelineGlass.edgeHighlight(colorScheme: colorScheme, floor: Color.primary.opacity(0.06))
                            .mask {
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .strokeBorder(lineWidth: 0.5)
                            }
                    #endif
                }
            #if !os(Android)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.2 : 0.04), radius: 12, y: 4)
            #endif
        case .edged, .soft, .paper, .neon, .frosted:
            // An explicit shape, not the concentric card: concentric takes
            // the radius as a minimum and inherits the screen's corner here,
            // which is how the envelope stopped matching its bubbles.
            Color.clear.modifier(ThemedBackground(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                insetDash: true,
            ))
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Self.surface(colorScheme: colorScheme)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Self.cornerRadius)
                            .strokeBorder(Theme.accent, lineWidth: 2)
                    }
                }
                .contentShape(.rect)
                .onTapGesture(perform: onTap)
                .accessibilityHidden(true)

            footerButton
        }
    }

    /// Scoped strictly to the bottom "Session ›" footer bar so accessibility
    /// center-point taps land on the visible footer instead of the bubbles
    /// stacked over the upper card area.
    @ViewBuilder
    private var footerButton: some View {
        let button = Button(action: onTap) {
            // Chevron styled and inset identically to the bubbles'
            // (bubble inset 6 + bubble padding 10), so the two columns
            // of chevrons align.
            HStack(spacing: Spacing.md) {
                if hiddenDoseCount > 0 {
                    Text("+\(hiddenDoseCount) more")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.secondaryLabel)
                }
                Spacer(minLength: 0)
                if let sessionID {
                    SharedSessionMark(sessionID: sessionID, diameter: 16)
                }
                Text("Session")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: TimelineDayLayout.envelopeFooterHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])

        if let accessibilityIdentifier {
            button.accessibilityIdentifier(accessibilityIdentifier)
        } else {
            button
        }
    }
}

/// Observable holder for ``CompoundExpansionState`` so both halves of a split
/// Now day slice observe and mutate the same expanded compound set.
@Observable
@MainActor
final class TimelineCompoundExpansion {
    private(set) var state = CompoundExpansionState()

    var expandedIDs: Set<UUID> {
        state.expandedIDs
    }

    func isExpanded(_ id: UUID) -> Bool {
        state.isExpanded(id)
    }

    func toggle(_ id: UUID) {
        state.toggle(id)
    }
}

extension EnvironmentValues {
    /// Shared compound-bubble expansion state across both halves of a split day slice.
    @Entry var timelineCompoundExpansion: TimelineCompoundExpansion?
}
