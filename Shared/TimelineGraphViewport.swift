import SwiftUI

/// The visible window of a ``TimelineGraphView`` and the moment it is read at,
/// held outside the graph so a host can drive it: the full-screen session
/// timeline's zoom and position sliders, its lane of dose labels, and its
/// readout all read and write this one box.
///
/// The graph writes ``extent`` when its curves change and ``readout`` when the
/// inspected moment moves; the host writes ``zoom``, ``panOffset`` and
/// ``inspectedMinute``. Every minute here counts from ``Extent/earliestDose``.
@MainActor @Observable
final class TimelineGraphViewport {
    /// Zoom over the graph's rest frame: 1 frames the active window, higher
    /// shows less time. Clamped to ``Extent/minZoom`` … ``maxZoom`` on read.
    var zoom: CGFloat = 1
    /// Minutes from the first dose to the visible window's left edge.
    var panOffset: Double = 0
    /// The moment the graph is read at, set by a touch on the graph or by the
    /// host (a tapped dose). `nil` at rest.
    var inspectedMinute: Double?

    /// What the graph can show; `nil` until its curves are computed.
    private(set) var extent: Extent?
    /// What the graph reads at ``inspectedMinute``.
    private(set) var readout: Readout?
    /// The gap between the graph's edge and its time axis, on either side.
    private(set) var plotInset: CGFloat = 0

    /// The most the graph zooms in.
    static let maxZoom: CGFloat = 10

    nonisolated struct Extent: Equatable {
        /// The instant minute 0 stands for.
        let earliestDose: Date
        /// Minutes the graph can scroll across, out to where the last curve ends.
        let totalSpan: Double
        /// Minutes shown at zoom 1.
        let restSpan: Double
        /// The zoom at which the whole ``totalSpan`` fits.
        let minZoom: CGFloat
    }

    struct Readout {
        let minute: Double
        let clockTime: String
        let elapsed: String
        let samples: [TimelineGraphCurves.ScrubSample]
        let heartRate: Int?
    }

    var effectiveZoom: CGFloat {
        guard let extent else { return 1 }
        return min(max(extent.minZoom, zoom), Self.maxZoom)
    }

    /// Minutes in the visible window.
    var visibleSpan: Double {
        guard let extent else { return 0 }
        return TimelineGraphWindow.visibleSpan(restSpan: extent.restSpan, totalSpan: extent.totalSpan, zoom: effectiveZoom)
    }

    /// Minute at the visible window's left edge.
    var visibleStart: Double {
        guard let extent else { return 0 }
        return TimelineGraphWindow.visibleStart(pan: panOffset, visibleSpan: visibleSpan, totalSpan: extent.totalSpan)
    }

    var maxPanOffset: Double {
        guard let extent else { return 0 }
        return max(0, extent.totalSpan - visibleSpan)
    }

    /// The instant a minute stands for.
    func date(atMinute minute: Double) -> Date? {
        extent.map { $0.earliestDose.addingTimeInterval(minute * 60) }
    }

    /// The minute an instant falls at.
    func minute(of date: Date) -> Double? {
        extent.map { date.timeIntervalSince($0.earliestDose) / 60 }
    }

    /// Zooms to `newZoom`, keeping the minute at the window's center where it is.
    func setZoom(_ newZoom: CGFloat) {
        guard let extent else { return }
        let center = visibleStart + visibleSpan / 2
        let clamped = min(max(extent.minZoom, newZoom), Self.maxZoom)
        let span = TimelineGraphWindow.visibleSpan(restSpan: extent.restSpan, totalSpan: extent.totalSpan, zoom: clamped)
        if zoom != clamped { zoom = clamped }
        let pan = min(max(0, center - span / 2), max(0, extent.totalSpan - span))
        if panOffset != pan { panOffset = pan }
    }

    /// Scrolls so the window's left edge is at `minute`.
    func setVisibleStart(_ minute: Double) {
        let pan = min(max(0, minute), maxPanOffset)
        if panOffset != pan { panOffset = pan }
    }

    /// Scrolls the least distance that brings `minute` into view, with a
    /// margin of a tenth of the window on either side.
    func reveal(minute: Double) {
        let span = visibleSpan
        guard span > 0 else { return }
        let margin = span / 10
        if minute < visibleStart + margin {
            setVisibleStart(minute - margin)
        } else if minute > visibleStart + span - margin {
            setVisibleStart(minute - span + margin)
        }
    }

    /// Fits the whole session in the window.
    func fitAll() {
        guard let extent else { return }
        if zoom != extent.minZoom { zoom = extent.minZoom }
        if panOffset != 0 { panOffset = 0 }
    }

    /// The x of `minute` in a view `width` wide that shares the graph's column.
    func x(ofMinute minute: Double, width: CGFloat) -> CGFloat {
        let span = visibleSpan
        guard span > 0 else { return plotInset }
        return plotInset + CGFloat((minute - visibleStart) / span) * max(0, width - plotInset * 2)
    }

    /// Written by the graph when its curves change.
    func update(extent newExtent: Extent) {
        guard extent != newExtent else { return }
        extent = newExtent
    }

    /// Written by the graph when its layout changes, so a view laid out in the
    /// same column can line up with its time axis.
    func update(plotInset newInset: CGFloat) {
        guard plotInset != newInset else { return }
        plotInset = newInset
    }

    /// Written by the graph when ``inspectedMinute`` moves or its curves change.
    func update(readout newReadout: Readout?) {
        readout = newReadout
    }
}

/// The windowing arithmetic ``TimelineGraphView`` and ``TimelineGraphViewport``
/// share, so a slider and a pinch land on the same frame.
nonisolated enum TimelineGraphWindow {
    static func visibleSpan(restSpan: Double, totalSpan: Double, zoom: CGFloat) -> Double {
        min(restSpan / Double(max(zoom, 0.0001)), totalSpan)
    }

    static func visibleStart(pan: Double, visibleSpan: Double, totalSpan: Double) -> Double {
        min(max(0, pan), max(0, totalSpan - visibleSpan))
    }
}
