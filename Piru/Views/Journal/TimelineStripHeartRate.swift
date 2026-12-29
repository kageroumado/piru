import SwiftUI

/// Heart-rate samples across the strip's recent stretch, ascending, and the
/// lane trace each slice draws from them. Empty when the health overlay is
/// off or nothing was recorded.
struct StripHeartRate: Equatable {
    /// Ascending by date: a slice's run is found by binary search, because a
    /// fortnight of wrist readings scanned once per slice is quadratic in the
    /// log's length.
    private let samples: [HeartRateSample]

    init(_ samples: [HeartRateSample]) {
        self.samples = samples.sorted { $0.date < $1.date }
    }

    /// The heart-rate band the lane maps: 40 bpm sits on the axis, 160 bpm at
    /// the trace's full width. Beyond either end the trace flattens rather
    /// than running out of the lane.
    private static let range: ClosedRange<Double> = 40 ... 160

    /// Fewer samples than this in a slice is a scatter, not a line, so the
    /// trace is skipped there.
    private static let minimumSamples = 6

    /// The samples recorded in `[bottomTime, topTime)`.
    func samples(from bottomTime: Date, to topTime: Date) -> ArraySlice<HeartRateSample> {
        let lower = samples.partitioningIndex { $0.date >= bottomTime }
        let upper = samples.partitioningIndex { $0.date >= topTime }
        return lower < upper ? samples[lower ..< upper] : []
    }

    /// One slice's samples as lane points. Empty when too few samples fall in
    /// the slice to read as a trace.
    func points(from bottomTime: Date, to topTime: Date, localY: (Date) -> CGFloat) -> [TimelineDayLayout.CurvePoint] {
        let inSlice = samples(from: bottomTime, to: topTime)
        guard inSlice.count >= Self.minimumSamples else { return [] }
        let low = Self.range.lowerBound
        let span = Self.range.upperBound - low
        return inSlice
            .map { sample in
                TimelineDayLayout.CurvePoint(
                    y: localY(sample.date),
                    v: min(max((sample.bpm - low) / span, 0), 1),
                )
            }
            .sorted { $0.y < $1.y }
    }
}
