import SwiftUI

/// One slice's bubbles placed on its axis: each group anchored at its time
/// and pushed into the past where it collides, the session envelopes fitted
/// inside the slice, a dot and connector per dose, and the gutter's time
/// labels.
struct StripCardLayout {
    let groups: [TimelineDayLayout.CardGroup]
    let envelopes: [TimelineDayLayout.SessionEnvelope]
    let doseDots: [TimelineDayLayout.DoseDot]
    let connectors: [TimelineDayLayout.Connector]
    /// The slice's height: its span on the map, or more where its bubbles
    /// overrun it.
    let totalHeight: CGFloat

    /// The layout of `groups` (newest first) in a slice `mapHeight` tall
    /// whose newest moment is `topTime`, with the day tag's rows
    /// (`reservedTop`) kept clear and Now at `nowY` when it lies in the
    /// slice. With `showsAxis` off nothing is positioned in time, so no
    /// session run is held inside the slice.
    init(
        groups slice: [TimelineDayLayout.CardGroup],
        topTime: Date,
        mapHeight: CGFloat,
        reservedTop: CGFloat,
        nowY: CGFloat?,
        showsAxis: Bool,
        localY: (Date) -> CGFloat,
    ) {
        var groups = slice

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
        func floorY(_ k: Int) -> CGFloat {
            k == 0
                ? padAbove[0] + reservedTop + TimelineGutterLabels.gap
                : groups[k - 1].bottomY + padBelow[k - 1] + TimelineDayLayout.groupGap + padAbove[k]
        }
        let lastCardBottomLimit = showsAxis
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
        totalHeight = max(mapHeight, deepestBottom + Self.sliceBottomMargin)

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
                    localY(min(endTime, topTime))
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

        let labelCenters = TimelineGutterLabels.doseLabelCenters(doseYs: groups.map(\.timeY), nowY: nowY)
        for k in groups.indices {
            groups[k].showsTimeLabel = labelCenters[k] != nil
            groups[k].labelY = labelCenters[k] ?? groups[k].timeY
        }

        self.groups = groups
        self.envelopes = envelopes
        self.doseDots = doseDots
        self.connectors = connectors
    }

    /// The vertical extent of every bubble group and session envelope.
    var cardSpans: [(top: CGFloat, bottom: CGFloat)] {
        groups.map { (top: $0.topY, bottom: $0.bottomY) }
            + envelopes.map { (top: $0.yStart, bottom: $0.yEnd) }
    }

    /// Clear space a session envelope keeps above the slice's bottom edge.
    private static let sliceBottomMargin: CGFloat = 12

    /// Room a slice's cards need so they never spill into the next day:
    /// every card stacked from under the day tag, with envelope padding
    /// counted for each group, down to ``sliceBottomMargin``.
    static func minimumHeight(groups: [TimelineDayLayout.CardGroup]) -> CGFloat {
        TimelineStripDayContent.reservedTop(breakAbove: 0) + TimelineGutterLabels.gap
            + groups.map(\.height).reduce(0, +)
            + CGFloat(max(0, groups.count - 1)) * TimelineDayLayout.groupGap
            + CGFloat(groups.count) * TimelineDayLayout.envelopePad * 2
            + TimelineDayLayout.envelopeFooterHeight + sliceBottomMargin
    }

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
}
