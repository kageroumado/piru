import Foundation
import Testing
@testable import Piru

/// The session graph's curve heights: compared across substances by dose, or
/// each substance scaled to its own peak.
@Suite("Session curve heights")
struct SessionCurveHeightTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private func dose(name: String, minutesIn: Double = 0, magnitude: Double) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: t0.addingTimeInterval(minutesIn * 60),
            amount: 20,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: 180,
            offsetEndMinutes: 360,
            afterglowEndMinutes: nil,
            totalMinutes: 360,
            doseIntensity: min(magnitude, 1),
            doseMagnitude: magnitude,
            tachyphylaxis: 0,
        )
    }

    private func peaks(_ doses: [ActiveSubstanceState], stacked: Bool, height: TimelineCurveHeight) -> [Double] {
        TimelineCurveModel.computeDerived(
            substances: doses, markers: [], stackRedoses: stacked, dayBounded: false, currentTime: t0,
            curveHeight: height,
        ).drawnPeaks
    }

    @Test
    func `By dose, a light dose of one substance stands under a heavy dose of another`() {
        let drawn = peaks([dose(name: "Heavyine", magnitude: 1), dose(name: "Lightine", minutesIn: 30, magnitude: 0.2)], stacked: false, height: .doseStrength)
        #expect(drawn[0] > drawn[1] + 0.1)
    }

    @Test
    func `Own peak lifts each substance's tallest curve to the top`() {
        let drawn = peaks([dose(name: "Heavyine", magnitude: 1), dose(name: "Lightine", minutesIn: 30, magnitude: 0.2)], stacked: false, height: .ownPeak)
        #expect(abs(drawn[0] - 1) < 0.02)
        #expect(abs(drawn[1] - 1) < 0.02)
    }

    @Test
    func `Own peak keeps a substance's lighter dose under its heavier one`() {
        let drawn = peaks([dose(name: "Testine", magnitude: 0.4), dose(name: "Testine", minutesIn: 400, magnitude: 1)], stacked: false, height: .ownPeak)
        #expect(abs(drawn[1] - 1) < 0.02)
        #expect(drawn[0] < drawn[1] - 0.1)
    }

    @Test
    func `Own peak brings a combined redose stack to the top`() {
        let doses = [
            dose(name: "Testine", magnitude: 0.5),
            dose(name: "Testine", minutesIn: 90, magnitude: 0.5),
            dose(name: "Lightine", minutesIn: 30, magnitude: 0.2),
        ]
        for peak in peaks(doses, stacked: true, height: .ownPeak) {
            #expect(abs(peak - 1) < 0.02)
        }
    }
}

/// Where the full-screen timeline hangs each dose's label.
@Suite("Dose lane packing")
struct DoseLanePackingTests {
    @Test
    func `Doses far apart share the top row, each label right of its line`() {
        let placements = DoseLanePacking.place(lineXs: [10, 200], pillWidth: 100, laneWidth: 400)
        #expect(placements.map(\.row) == [0, 0])
        #expect(placements.map(\.pillX) == [10 + DoseLanePacking.hang, 200 + DoseLanePacking.hang])
        #expect(placements.allSatisfy { !$0.flipped })
    }

    @Test
    func `A dose too close to the next steps down a row`() {
        let placements = DoseLanePacking.place(lineXs: [10, 40], pillWidth: 100, laneWidth: 400)
        #expect(placements[1].row == 0)
        #expect(placements[0].row == 1)
    }

    @Test
    func `A label that would run off the lane hangs left of its line`() {
        let placement = DoseLanePacking.place(lineXs: [380], pillWidth: 100, laneWidth: 400)[0]
        #expect(placement.flipped)
        #expect(placement.pillX == 380 - DoseLanePacking.hang - 100)
    }

    @Test
    func `No line runs behind a label above it, and no two labels in a row overlap`() {
        let xs = stride(from: 0.0, through: 250, by: 13).map { CGFloat($0) }
        let pillWidth: CGFloat = 100
        let placements = DoseLanePacking.place(lineXs: xs, pillWidth: pillWidth, laneWidth: 400)
        #expect(placements.count == xs.count)
        for placement in placements {
            for other in placements where other.index != placement.index {
                let pill = other.pillX ... other.pillX + pillWidth
                if other.row < placement.row {
                    #expect(!pill.contains(placement.lineX))
                }
                if other.row == placement.row {
                    let mine = placement.pillX ... placement.pillX + pillWidth
                    #expect(!mine.overlaps(pill))
                }
            }
        }
    }
}

/// The full-screen timeline's window, driven by its sliders and lane.
@Suite("Timeline graph viewport")
struct TimelineGraphViewportTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private func viewport() -> TimelineGraphViewport {
        let viewport = TimelineGraphViewport()
        viewport.update(extent: .init(earliestDose: t0, totalSpan: 600, restSpan: 300, minZoom: 0.5))
        return viewport
    }

    @Test
    func `Zooming keeps the minute at the center of the window`() {
        let viewport = viewport()
        viewport.setZoom(2)
        #expect(viewport.visibleSpan == 150)
        #expect(viewport.visibleStart == 75)
    }

    @Test
    func `Scrolling stops where the session ends`() {
        let viewport = viewport()
        viewport.setZoom(2)
        viewport.setVisibleStart(1_000)
        #expect(viewport.visibleStart == 450)
    }

    @Test
    func `Revealing a dose past the window scrolls only as far as it needs`() {
        let viewport = viewport()
        viewport.setZoom(2)
        viewport.reveal(minute: 500)
        #expect(viewport.visibleStart == 365)
        viewport.reveal(minute: 400)
        #expect(viewport.visibleStart == 365)
    }

    @Test
    func `Show All fits the whole session`() {
        let viewport = viewport()
        viewport.setZoom(4)
        viewport.fitAll()
        #expect(viewport.visibleStart == 0)
        #expect(viewport.visibleSpan == 600)
    }

    @Test
    func `A minute maps to the same x as on the graph's axis`() {
        let viewport = viewport()
        viewport.update(plotInset: 10)
        #expect(viewport.x(ofMinute: 150, width: 320) == 160)
        #expect(viewport.minute(of: t0.addingTimeInterval(90 * 60)) == 90)
    }
}
