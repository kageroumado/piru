import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Piru

@Suite("TimelineOpeningTarget")
@MainActor
struct TimelineOpeningTargetTests {
    private func slice(
        day: Int, nowY: CGFloat?, height: CGFloat, showsAxis: Bool = true,
        envelopes: [TimelineDayLayout.SessionEnvelope] = [],
    ) -> TimelineDayLayout {
        TimelineDayLayout(
            date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400),
            isToday: nowY != nil,
            style: .init(showsAxis: showsAxis, bubbleStyle: .full, pkMode: false),
            showsLiveEdge: nowY != nil,
            breakAbove: 0,
            fadesAxisBelow: false,
            cardGroups: [],
            envelopes: envelopes,
            series: [],
            doseDots: [],
            connectors: [],
            noteMarks: [],
            milestones: [],
            wordState: nil,
            heartRate: [],
            hourTicks: [],
            nowY: nowY,
            mapHeight: height,
            totalHeight: height,
        )
    }

    /// Where Now lands on screen for a target: the slice's top sits at a·(V − H).
    private func nowOnScreen(_ target: TimelineOpeningTarget, nowY: CGFloat, sliceHeight: CGFloat, viewport: CGFloat) -> CGFloat {
        target.anchor.y * (viewport - sliceHeight) + nowY
    }

    @Test
    func `Now far down a tall slice lands a third of the way down the screen`() throws {
        let days = [slice(day: 2, nowY: 1_400, height: 3_000), slice(day: 1, nowY: nil, height: 2_000)]
        let target = try #require(TimelineOpeningTarget.resolve(days, viewportHeight: 900))
        #expect(target.id == days[0].id)
        let onScreen = nowOnScreen(target, nowY: 1_400, sliceHeight: 3_000, viewport: 900)
        #expect(abs(onScreen - 900 * TimelineOpeningTarget.screenFraction) < 0.5)
    }

    @Test
    func `A list splits the Now slice so its lower row opens with Now a third of the way down`() throws {
        // A long-acting dose: ~13 h of projection above Now on a short screen
        // under the pinned meds card.
        let days = [slice(day: 2, nowY: 1_640, height: 2_200), slice(day: 1, nowY: nil, height: 2_000)]
        let viewport: CGFloat = 418
        let split = try #require(TimelineOpeningTarget.split(days, viewportHeight: viewport))
        #expect(split.id == days[0].id)
        // The lower row's top is at the screen's top, so Now sits nowY − y down.
        #expect(abs((1_640 - split.y) - viewport * TimelineOpeningTarget.screenFraction) < 1)
    }

    @Test
    func `With the axis off the Now slice is drawn once, as a list`() {
        // The list ignores the time layout, so a cut at Now's mapped height
        // would draw the day twice: a clipped copy above, then all of it.
        let days = [slice(day: 2, nowY: 1_640, height: 2_200, showsAxis: false), slice(day: 1, nowY: nil, height: 2_000, showsAxis: false)]
        #expect(TimelineOpeningTarget.split(days, viewportHeight: 418) == nil)
        #expect(TimelineOpeningTarget.resolve(days, viewportHeight: 900) == nil)
    }

    @Test
    func `Nothing active leaves the slice whole`() {
        let days = [slice(day: 2, nowY: 40, height: 1_200)]
        #expect(TimelineOpeningTarget.split(days, viewportHeight: 418) == nil)
    }

    @Test
    func `An unmeasured screen leaves the slice whole`() {
        let days = [slice(day: 2, nowY: 1_400, height: 3_000)]
        #expect(TimelineOpeningTarget.split(days, viewportHeight: 0) == nil)
    }

    @Test
    func `Now near the top opens the strip at its top`() {
        let days = [slice(day: 2, nowY: 60, height: 3_000)]
        #expect(TimelineOpeningTarget.resolve(days, viewportHeight: 900) == nil)
    }

    @Test
    func `A strip without Now opens at its top`() {
        let days = [slice(day: 2, nowY: nil, height: 3_000)]
        #expect(TimelineOpeningTarget.resolve(days, viewportHeight: 900) == nil)
    }

    @Test
    func `The anchor stays inside the slice`() throws {
        let days = [slice(day: 2, nowY: 590, height: 600)]
        let target = try #require(TimelineOpeningTarget.resolve(days, viewportHeight: 900))
        #expect((0 ... 1).contains(target.anchor.y))
    }

    @Test
    func `The cut moves above a session envelope it would run through`() throws {
        // Ideal cut: 1,640 − 0.3 × 418 ≈ 1,515, inside an envelope from 1,480 to 1,700.
        let envelope = TimelineDayLayout.SessionEnvelope(id: UUID(), yStart: 1_480, yEnd: 1_700, hiddenDoseCount: 0)
        let days = [slice(day: 2, nowY: 1_640, height: 2_200, envelopes: [envelope])]
        let split = try #require(TimelineOpeningTarget.split(days, viewportHeight: 418))
        #expect(split.y < 1_480)
        #expect(split.y >= 1_480 - 10)
    }

    @Test
    func `An envelope too far above Now keeps the cut where Now opens on screen`() throws {
        // Clearing this envelope would put the cut ~1,200 points above Now, past the screen.
        let envelope = TimelineDayLayout.SessionEnvelope(id: UUID(), yStart: 400, yEnd: 1_700, hiddenDoseCount: 0)
        let days = [slice(day: 2, nowY: 1_640, height: 2_200, envelopes: [envelope])]
        let split = try #require(TimelineOpeningTarget.split(days, viewportHeight: 418))
        #expect(abs((1_640 - split.y) - 418 * TimelineOpeningTarget.screenFraction) < 1)
    }

    @Test
    func `An envelope reaching the slice top skips the split instead of cutting the top card`() {
        // Ideal cut: 200 - 0.3 * 500 = 50, inside an envelope from 4 to 240.
        // Clearing moves above y = 0 while Now (200) is still within 0.7 * 500 = 350.
        let envelope = TimelineDayLayout.SessionEnvelope(id: UUID(), yStart: 4, yEnd: 240, hiddenDoseCount: 0)
        let days = [slice(day: 2, nowY: 200, height: 1_200, envelopes: [envelope])]
        #expect(TimelineOpeningTarget.split(days, viewportHeight: 500) == nil)
    }
}
