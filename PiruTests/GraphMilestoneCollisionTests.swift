import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Piru

/// Two milestones close together never print their clock times over each other:
/// the less important time goes and its glyph stays.
@Suite("GraphMilestoneCollision")
@MainActor
struct GraphMilestoneCollisionTests {
    private typealias Renderer = TimelineGraphRenderer
    private typealias Metrics = TimelineGraphRenderer.MilestoneMetrics

    private let geom = Renderer.GraphGeometry(inset: 12, top: 40, width: 300, height: 120)
    private let eightAM = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 0))!

    private func mark(_ symbol: String, x: CGFloat, y: CGFloat = 60, label: String = "~1:36 PM") -> TimelineGraphAnnotations.Placement {
        TimelineGraphAnnotations.Placement(id: "\(symbol)|\(x)", x: x, y: y, symbol: symbol, color: .orange, label: label, showsLabel: true)
    }

    private func resolved(_ marks: [TimelineGraphAnnotations.Placement]) -> [Bool] {
        var marks = marks
        TimelineGraphAnnotations.resolveTimeCollisions(&marks, geom: geom)
        return marks.map(\.showsLabel)
    }

    private func state(_ name: String, from start: Date, boundaries: [Double]) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: start,
            amount: 20,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: boundaries[0],
            comeupEndMinutes: boundaries[1],
            peakEndMinutes: boundaries[2],
            offsetEndMinutes: boundaries[3],
            afterglowEndMinutes: nil,
            totalMinutes: boundaries[3],
            doseIntensity: 1,
            doseMagnitude: 1,
            tachyphylaxis: 0,
        )
    }

    /// The milestones a graph of `substances` draws, on the entry page's chart
    /// at an iPhone 18 Pro Max's width.
    private func placements(
        _ substances: [ActiveSubstanceState], zoomedTo window: ClosedRange<Double>? = nil,
    ) -> (marks: [TimelineGraphAnnotations.Placement], geom: Renderer.GraphGeometry) {
        let derived = TimelineCurveModel.computeDerived(
            substances: substances, markers: [], stackRedoses: false, dayBounded: false, currentTime: eightAM,
        )
        var renderer = Renderer(
            substances: substances,
            markers: [],
            noteMarkers: [],
            derived: derived,
            currentTime: eightAM,
            compact: false,
            stackRedoses: false,
            showNowIndicator: false,
            highlighted: nil,
            chartFrame: true,
            vitals: nil,
            vitalsBandEnlarged: false,
            laneMode: false,
            showCompactMarkers: false,
            scrubX: nil,
        )
        renderer.showsMilestones = true
        let geom = renderer.geometry(for: CGSize(width: 375, height: 176))
        let end = substances.map { $0.doseTimestamp.timeIntervalSince(eightAM) / 60 + $0.totalMinutes }.max() ?? 0
        let window = window ?? 0 ... end * 1.03
        let marks = renderer.milestonePlacements(
            geom: geom, visibleStart: window.lowerBound, visibleSpan: window.upperBound - window.lowerBound,
        )
        return (marks, geom)
    }

    private func overlappingTimes(_ marks: [TimelineGraphAnnotations.Placement], geom: Renderer.GraphGeometry) -> Int {
        let frames = marks.filter(\.showsLabel).map {
            TimelineGraphAnnotations.timeFrame(x: $0.x, y: $0.y, label: $0.label, geom: geom)
        }
        return frames.indices.reduce(0) { count, index in
            count + frames[(index + 1)...].count { $0.intersects(frames[index]) }
        }
    }

    private func concerta() throws -> ActiveSubstanceState {
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Concerta", timestamp: eightAM,
        )
        return try #require(ActiveSubstanceState.from(entry: entry, tint: .neutral))
    }

    @Test
    func `Concerta keeps its peak time and drops the offset time beside it`() throws {
        let (marks, geom) = try placements([concerta()])
        #expect(marks.map(\.symbol) == [DosePhaseGlyph.comeup, DosePhaseGlyph.peak, DosePhaseGlyph.offset, DosePhaseGlyph.ended])
        #expect(marks.map(\.showsLabel) == [true, true, false, true])
        #expect(overlappingTimes(marks, geom: geom) == 0)
    }

    @Test
    func `Zooming in on Concerta's peak brings the offset time back`() throws {
        let dose = try concerta()
        let (marks, geom) = placements([dose], zoomedTo: dose.comeupEndMinutes - 120 ... dose.peakEndMinutes + 120)
        #expect(marks.map(\.symbol) == [DosePhaseGlyph.peak, DosePhaseGlyph.offset])
        #expect(marks.map(\.showsLabel) == [true, true])
        #expect(overlappingTimes(marks, geom: geom) == 0)
    }

    @Test(arguments: Array(stride(from: 0.0, through: 240, by: 15)))
    func `Two doses never print one time over another`(minutesApart: Double) {
        let first = state("First", from: eightAM, boundaries: [30, 75, 180, 360])
        let second = state("Second", from: eightAM.addingTimeInterval(minutesApart * 60), boundaries: [20, 60, 120, 300])
        let (marks, geom) = placements([first, second])
        #expect(marks.count { $0.symbol == DosePhaseGlyph.peak } == 2, "every glyph stays")
        #expect(marks.contains { $0.showsLabel })
        #expect(overlappingTimes(marks, geom: geom) == 0)
    }

    @Test
    func `Times with room between them all stay`() {
        #expect(resolved([mark(DosePhaseGlyph.peak, x: 100), mark(DosePhaseGlyph.offset, x: 160)]) == [true, true])
    }

    @Test
    func `Times at different heights both stay`() {
        #expect(resolved([mark(DosePhaseGlyph.peak, x: 100, y: 50), mark(DosePhaseGlyph.offset, x: 130, y: 90)]) == [true, true])
    }

    @Test
    func `The peak's time wins whichever order the milestones come in`() {
        #expect(resolved([mark(DosePhaseGlyph.comeup, x: 100), mark(DosePhaseGlyph.peak, x: 130)]) == [false, true])
        #expect(resolved([mark(DosePhaseGlyph.peak, x: 100), mark(DosePhaseGlyph.offset, x: 130)]) == [true, false])
    }

    @Test
    func `A time gives way to another milestone's glyph`() {
        // The second stack sits half a stack lower, so its glyph is level with the first's time.
        let lower = 60 + Metrics.stackHeight / 2
        #expect(resolved([mark(DosePhaseGlyph.peak, x: 100), mark(DosePhaseGlyph.offset, x: 112, y: lower)]) == [false, true])
    }

    @Test
    func `A Chinese or Korean time is measured with its wide characters`() {
        #expect(abs(Metrics.labelWidth("~下午1:36") - (Metrics.wideLabelAdvance * 2 + Metrics.labelAdvance * 5)) < 0.001)
        #expect(resolved([
            mark(DosePhaseGlyph.peak, x: 100, label: "~下午1:36"),
            mark(DosePhaseGlyph.offset, x: 143, label: "~下午2:51"),
        ]) == [true, false])
    }
}
