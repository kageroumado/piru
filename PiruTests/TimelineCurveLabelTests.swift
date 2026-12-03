import CoreGraphics
import SwiftUI
import Testing
@testable import Piru

/// Where a curve's name label lands in one day slice. Points run y ascending,
/// newest first: the first point is the slice's top (later in the day), the
/// last its bottom (earlier). A curve crossing the day line is cut there, and
/// both slices draw the cut point: the older slice as its first, the newer
/// one as its last.
@Suite("TimelineCurveLabel")
struct TimelineCurveLabelTests {
    private func series(_ values: [Double], below: Double? = nil) -> TimelineDayLayout.CurveSeries {
        TimelineDayLayout.CurveSeries(
            color: .pink,
            points: values.enumerated().map { TimelineDayLayout.CurvePoint(y: CGFloat($0.offset) * 10, v: $0.element) },
            label: "Fexofenadine",
            valueBelow: below,
        )
    }

    @Test
    func `A curve inside the slice is named at its peak`() {
        #expect(series([0, 0.2, 0.7, 0.4, 0], below: 0).labelPeak?.y == 20)
    }

    @Test
    func `A dose climbing past midnight is named in the next day, not at the cut`() {
        // Yesterday's slice: taken late, still rising at the slice's top.
        let yesterday = series([0.6, 0.5, 0.3, 0.1, 0], below: 0)
        // Today's slice: the same curve peaks after midnight, then fades.
        let today = series([0, 0.3, 0.8, 0.7, 0.6], below: 0.59)
        #expect(yesterday.labelPeak == nil)
        #expect(today.labelPeak?.y == 20)
    }

    @Test
    func `A tail carried over from yesterday leaves the label on today's own dose`() {
        // Today: this morning's dose crests at 0.5 while last night's tail
        // is still higher where the slice begins, and higher yet below it.
        let today = series([0, 0.2, 0.5, 0.3, 0.6, 0.7], below: 0.75)
        #expect(today.labelPeak?.y == 20)
    }

    @Test
    func `A slice with only a fading tail names nothing`() {
        #expect(series([0, 0.1, 0.3, 0.5], below: 0.55).labelPeak == nil)
    }

    @Test
    func `A peak falling exactly on the cut is named once, in the newer slice`() {
        let older = series([0.9, 0.7, 0.4, 0], below: 0)
        let newer = series([0, 0.4, 0.7, 0.9], below: 0.89)
        #expect(older.labelPeak == nil)
        #expect(newer.labelPeak?.y == 30)
    }

    @Test
    func `A plateau running across the cut is named once, in the newer slice`() {
        let older = series([1, 1, 1, 0.6, 0], below: 0)
        let newer = series([0, 0.5, 1, 1, 1], below: 1)
        #expect(older.labelPeak == nil)
        #expect(newer.labelPeak?.y == 20)
    }

    @Test
    func `A cut with nothing known below it is never a crest`() {
        #expect(series([0, 0.4, 0.7, 0.9]).labelPeak == nil)
    }
}
