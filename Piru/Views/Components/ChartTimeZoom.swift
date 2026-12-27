import Charts
import SwiftUI

/// The x range a pinch-zoomable time chart works in: its whole domain, the slice it opens on (ending
/// at the domain's end), and the narrowest slice a pinch reaches.
struct ChartTimeFrame: Equatable {
    let domain: ClosedRange<Date>
    /// Seconds on screen before any pinch.
    let opening: TimeInterval
    /// The fewest seconds a pinch narrows the chart to.
    let minimum: TimeInterval

    /// - Parameter opening: the slice to open on, the whole domain when `nil`. A slice within 5% of
    ///   the whole opens on the whole, since it would scroll only a few points.
    init(domain: ClosedRange<Date>, opening: TimeInterval? = nil, minimum: TimeInterval) {
        self.domain = domain
        let length = domain.upperBound.timeIntervalSince(domain.lowerBound)
        self.opening = opening.map { $0 * 1.05 < length ? $0 : length } ?? length
        self.minimum = min(minimum, length)
    }

    var length: TimeInterval {
        domain.upperBound.timeIntervalSince(domain.lowerBound)
    }

    /// Seconds on screen for a pinch's `zoom`, `nil` being the opening slice.
    func visibleLength(_ zoom: TimeInterval?) -> TimeInterval {
        min(max(zoom ?? opening, minimum), length)
    }

    /// Where a slice of `visible` seconds starts when it asks to start at `start`: inside the domain,
    /// and at the newest slice when `start` is `nil`.
    fileprivate func clampedStart(_ start: Date?, visible: TimeInterval) -> Date {
        let latest = domain.upperBound.addingTimeInterval(-visible)
        return min(max(start ?? latest, domain.lowerBound), latest)
    }
}

extension View {
    /// Pinch a Swift Charts time axis to zoom it: two fingers narrow or widen the visible slice
    /// around the point between them, between `frame.minimum` and the whole domain; a slice
    /// narrower than the domain scrolls sideways across all of it; a double tap goes back to the
    /// opening slice.
    ///
    /// `zoom` is the visible length a pinch set, `nil` for the opening slice; the chart reads it
    /// through ``ChartTimeFrame/visibleLength(_:)`` to fit its tick marks to the slice on screen. It
    /// goes back to `nil` when the frame changes. The chart keeps its own `chartXScale(domain:)`,
    /// set to `frame.domain`.
    func chartTimeZoom(_ zoom: Binding<TimeInterval?>, in frame: ChartTimeFrame) -> some View {
        modifier(ChartTimeZoomModifier(zoom: zoom, frame: frame))
    }
}

private struct ChartTimeZoomModifier: ViewModifier {
    @Binding var zoom: TimeInterval?
    let frame: ChartTimeFrame

    @State private var tracking = ChartTimeZoomTracking()

    func body(content: Content) -> some View {
        #if os(Android)
            content
        #else
            if frame.length > 0 {
                let visible = frame.visibleLength(zoom)
                let tracking = self.tracking
                content
                    .chartScrollableAxes(visible < frame.length - 1 ? .horizontal : [])
                    .chartXVisibleDomain(length: visible)
                    .chartScrollPosition(x: Binding(
                        get: { frame.clampedStart(tracking.start(in: frame), visible: frame.visibleLength(zoom)) },
                        set: { tracking.scrolled(to: $0, in: frame) },
                    ))
                    .chartBackground { proxy in
                        GeometryReader { geometry in
                            let plot = proxy.plotContainerFrame.map { geometry[$0] } ?? .zero
                            Color.clear
                                .onChange(of: plot, initial: true) { tracking.plot = plot }
                        }
                    }
                    .chartPinch(changed: pinched, ended: { tracking.pinch = nil })
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            tracking.scrolled(to: nil, in: frame)
                            withAnimation(.snappy) { zoom = nil }
                        },
                        including: zoom == nil ? .subviews : .all,
                    )
                    .onChange(of: frame) { zoom = nil }
            } else {
                content
            }
        #endif
    }

    /// Scales the slice the pinch began on by `magnification`, keeping the instant under the
    /// fingers where it was.
    private func pinched(_ magnification: CGFloat, at x: CGFloat) {
        guard magnification > 0 else { return }
        let base = tracking.pinch ?? {
            let length = frame.visibleLength(zoom)
            let plot = tracking.plot
            return ChartTimeZoomTracking.Pinch(
                start: frame.clampedStart(tracking.start(in: frame), visible: length),
                length: length,
                fraction: plot.width > 0 ? Double(min(max((x - plot.minX) / plot.width, 0), 1)) : 0.5,
            )
        }()
        tracking.pinch = base
        let length = min(max(base.length / Double(magnification), frame.minimum), frame.length)
        let anchor = base.start.addingTimeInterval(base.length * base.fraction)
        tracking.scrolled(to: anchor.addingTimeInterval(-length * base.fraction), in: frame)
        zoom = length
    }
}

/// What a zoomable chart tracks outside SwiftUI's invalidation: a scroll moves the start every frame
/// and the chart's marks depend on none of it. A pinch redraws through the `zoom` binding, which
/// then reads the start it left here.
private final class ChartTimeZoomTracking {
    struct Pinch {
        let start: Date
        let length: TimeInterval
        /// Where the fingers came down across the plot, 0 at its leading edge.
        let fraction: Double
    }

    /// The leading edge the chart was scrolled or pinched to, and the frame it was set in.
    private var position: (start: Date, frame: ChartTimeFrame)?
    /// The plot's visible area in the chart's own coordinates.
    var plot: CGRect = .zero
    /// The slice the pinch in progress began on.
    var pinch: Pinch?

    /// The scrolled start, `nil` when the chart sits where it opened or the frame has changed since.
    func start(in frame: ChartTimeFrame) -> Date? {
        guard let position, position.frame == frame else { return nil }
        return position.start
    }

    func scrolled(to start: Date?, in frame: ChartTimeFrame) {
        position = start.map { ($0, frame) }
    }
}
