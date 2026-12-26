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

    @Test
    func `Tall envelope fallback snaps the cut to the gap between individual bubbles rather than slicing one in half`() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let items = (0 ..< 12).map { i in
            TimelineDayLayout.CardItem(
                entry: DoseEntry(substance: "MDMA", amount: 120, unit: "mg", route: .oral, timestamp: t0.addingTimeInterval(Double(-i) * 600)),
                displayName: "MDMA",
                color: .pink,
                remainingFraction: 0.9,
                state: nil,
            )
        }
        var group = TimelineDayLayout.CardGroup(
            id: items[0].id,
            items: items,
            representativeTime: t0,
            timeY: 1_200,
            sessionID: UUID(),
            cardHeight: 58,
            topY: 1_000,
            inSession: true,
        )
        group.labelY = 1_200
        let envelope = TimelineDayLayout.SessionEnvelope(id: UUID(), yStart: 994, yEnd: 1_760, hiddenDoseCount: 0)
        let day = TimelineDayLayout(
            date: t0,
            isToday: true,
            style: .init(showsAxis: true, bubbleStyle: .full, pkMode: true),
            showsLiveEdge: true,
            breakAbove: 0,
            fadesAxisBelow: false,
            cardGroups: [group],
            envelopes: [envelope],
            series: [],
            doseDots: [],
            connectors: [],
            noteMarks: [],
            milestones: [],
            wordState: nil,
            heartRate: [],
            hourTicks: [],
            nowY: 1_640,
            mapHeight: 2_200,
            totalHeight: 2_200,
        )
        // Ideal cut = 1640 - 0.3 * 418 = 1515, which lies inside item index 8 (top 1496, bottom 1554).
        let split = try #require(TimelineOpeningTarget.split([day], viewportHeight: 418))
        let item8Top: CGFloat = 1_000 + 8 * (58 + TimelineDayLayout.cardSpacing)
        let item8Bottom = item8Top + 58
        #expect(!(split.y > item8Top && split.y < item8Bottom), "Split \(split.y) must not cut inside bubble [\(item8Top), \(item8Bottom)]")
    }

    @Test
    func `DoseElapsedLabel applies to future doses and formats countdown`() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let future = now.addingTimeInterval(3 * 3_600)
        #expect(DoseElapsedLabel.applies(to: future, now: now))
        #expect(DoseElapsedLabel.label(elapsed: now.timeIntervalSince(future)) == "in 3h")
    }

    @Test
    func `Split bands partition accessibility ownership across every y with zero duplicates`() {
        let totalHeight: CGFloat = 2_000
        let splitY: CGFloat = 850
        for y in stride(from: CGFloat(0), through: totalHeight, by: 25) {
            let ownedByUpper = TimelineStripDayContent.bandOwnsElement(
                anchorY: y, bandStart: 0, bandEnd: splitY, totalHeight: totalHeight, isSplit: true,
            )
            let ownedByLower = TimelineStripDayContent.bandOwnsElement(
                anchorY: y, bandStart: splitY, bandEnd: totalHeight, totalHeight: totalHeight, isSplit: true,
            )
            #expect(ownedByUpper != ownedByLower, "y=\(y) must be owned by exactly one half of the split")
        }
    }

    @Test
    func `Timeline session accessibility identifier formats day key cleanly`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26)))
        #expect(TimelineStripDayContent.sessionAccessibilityIdentifier(dayDate: date, index: 0, calendar: calendar) == "timeline.session.2026-12-26")
        #expect(TimelineStripDayContent.sessionAccessibilityIdentifier(dayDate: date, index: 1, calendar: calendar) == "timeline.session.2026-12-26.2")
    }
}
