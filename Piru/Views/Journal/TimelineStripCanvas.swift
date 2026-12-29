import SwiftUI

/// The strip's full-width canvas for one band of a day slice, as a stack of
/// tiles each painted by ``TimelineStripPainter``.
struct TimelineStripCanvas: View {
    let day: TimelineDayLayout
    let band: TimelineStripBand
    let bubbleLeft: CGFloat
    let columnX: CGFloat
    let milestoneColor: Color
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    /// The hour pills' text size, which the canvas cannot scale itself.
    @ScaledMetric(relativeTo: .footnote) private var hourMarkFontSize = TimelineGutterFont.primary.size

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

    var body: some View {
        let bands = Self.tileBands(totalHeight: day.totalHeight, yRange: band.start ..< band.end)
        VStack(spacing: 0) {
            ForEach(bands, id: \.sliceY) { band in
                Canvas { context, size in
                    context.clip(to: Path(CGRect(origin: .zero, size: size)))
                    context.translateBy(x: 0, y: -band.sliceY)
                    TimelineStripPainter(
                        day: day,
                        size: CGSize(width: size.width, height: day.totalHeight),
                        visibleY: (band.sliceY - Self.tileOverdraw) ... (band.sliceY + band.height + Self.tileOverdraw),
                        bubbleLeft: bubbleLeft,
                        columnX: columnX,
                        milestoneColor: milestoneColor,
                        differentiateWithoutColor: differentiateWithoutColor,
                        hourMarkFontSize: hourMarkFontSize,
                    ).draw(in: &context)
                }
                .frame(height: band.height)
            }
        }
    }
}
