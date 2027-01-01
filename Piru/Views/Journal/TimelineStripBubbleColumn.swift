import SwiftUI

/// The glass bubble column of one band of a day slice: the session envelopes,
/// then every card group's bubbles over them, shifted by the compounds open
/// above them.
struct TimelineStripBubbleColumn: View {
    let day: TimelineDayLayout
    let width: CGFloat
    let band: TimelineStripBand
    /// Height the bottom band grows by to hold expanded compound rows.
    let extraBottom: CGFloat
    let expandedChildHeight: CGFloat
    let expansionLayout: TimelineDayLayout.ExpansionLayout
    let expansion: TimelineCompoundExpansion
    let onEntryTap: (TimelineDayLayout.CardItem) -> Void
    let onSessionTap: (UUID) -> Void

    /// Horizontal inset of every bubble within its column, so a session
    /// envelope's edge stays visible around the bubbles it wraps.
    static let bubbleInset: CGFloat = 6
    /// How far past the band a bubble or envelope is still laid out.
    private static let cullMargin: CGFloat = 16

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
        let visibleBandEnd = band.end + extraBottom
        let minY = band.start - Self.cullMargin
        let maxY = visibleBandEnd + Self.cullMargin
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
        ZStack(alignment: .topLeading) {
            StripEnvelopeLayer(
                dayDate: day.date,
                envelopes: indexedEnvelopes,
                width: width,
                band: band,
                expansionLayout: expansionLayout,
                onSessionTap: onSessionTap,
            )
            StripBubbleLayer(
                groups: visibleGroups,
                style: day.style,
                band: band,
                visibleBandEnd: visibleBandEnd,
                expandedChildHeight: expandedChildHeight,
                expansionLayout: expansionLayout,
                expansion: expansion,
                onEntryTap: onEntryTap,
                onSessionTap: onSessionTap,
            )
        }
        .frame(width: width, alignment: .topLeading)
    }
}

/// Each visible session's envelope: the tappable tray in the band that owns
/// its footer, the bare frosted surface in the other half of a split slice.
private struct StripEnvelopeLayer: View {
    let dayDate: Date
    let envelopes: [(offset: Int, element: TimelineDayLayout.SessionEnvelope)]
    let width: CGFloat
    let band: TimelineStripBand
    let expansionLayout: TimelineDayLayout.ExpansionLayout
    let onSessionTap: (UUID) -> Void
    @Environment(\.selectedRecord) private var selectedRecord

    var body: some View {
        ForEach(envelopes, id: \.element.id) { index, envelope in
            let adjusted = expansionLayout.envelopeBounds[envelope.id]
            let yStart = adjusted?.yStart ?? envelope.yStart
            let yEnd = adjusted?.yEnd ?? envelope.yEnd
            let footerAnchorY = yEnd - TimelineDayLayout.envelopeFooterHeight / 2
            let ownsEnvelope = band.owns(footerAnchorY)
            let isSelected = selectedRecord == .session(id: envelope.id)
            let envelopeY = yStart - band.start
            if ownsEnvelope {
                SessionEnvelopeButton(
                    sessionID: envelope.id,
                    hiddenDoseCount: envelope.hiddenDoseCount,
                    isSelected: isSelected,
                    accessibilityIdentifier: TimelineStripBubbleColumn.sessionAccessibilityIdentifier(dayDate: dayDate, index: index),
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
    }
}

/// Every visible card group's bubbles in one glass container, a compound's
/// ingredients under it while it is open.
private struct StripBubbleLayer: View {
    let groups: [TimelineDayLayout.CardGroup]
    let style: TimelineDayLayout.Style
    let band: TimelineStripBand
    let visibleBandEnd: CGFloat
    let expandedChildHeight: CGFloat
    let expansionLayout: TimelineDayLayout.ExpansionLayout
    let expansion: TimelineCompoundExpansion
    let onEntryTap: (TimelineDayLayout.CardItem) -> Void
    let onSessionTap: (UUID) -> Void

    private static let bubbleInset = TimelineStripBubbleColumn.bubbleInset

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

    var body: some View {
        // Zero spacing: stacked bubbles sit 8 pt apart, and a partial glass
        // merge between neighbors reads as a smear, so they never blend.
        GlassEffectContainer(spacing: 0) {
            ZStack(alignment: .topLeading) {
                ForEach(groups) { group in
                    let groupShift = expansionLayout.groupOffsets[group.id] ?? 0
                    let shiftedTop = group.topY + groupShift
                    let positioned = positionedItems(in: group, shiftedTop: shiftedTop)
                    ForEach(positioned) { entry in
                        let item = entry.item
                        let ownsItem = band.owns(entry.midY)
                        let intersectsBand = entry.bottomY > band.start && entry.topY < visibleBandEnd
                        let itemY = entry.topY - band.start
                        if item.isCompound {
                            let isExpanded = expansion.isExpanded(item.id)
                            if ownsItem || intersectsBand {
                                TimelineCompoundBubble(
                                    item: item,
                                    style: style.bubbleStyle,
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
                                    let ownsIngredient = band.owns(ingMidY)
                                    let ingIntersectsBand = (ingredient.topY + ingredient.height) > band.start && ingredient.topY < visibleBandEnd
                                    let ingY = ingredient.topY - band.start
                                    if ownsIngredient || ingIntersectsBand {
                                        TimelineDoseBubble(
                                            item: ingredient.item,
                                            style: .compact,
                                            pkMode: style.pkMode,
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
                                style: style.bubbleStyle,
                                pkMode: style.pkMode,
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
