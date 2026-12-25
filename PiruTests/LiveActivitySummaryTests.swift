import Foundation
import Testing
@testable import Piru

@Suite("LiveActivitySummary")
struct LiveActivitySummaryTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let pink = P3Color(red: 0.95, green: 0.68, blue: 0.80)
    private let amber = P3Color(red: 0.96, green: 0.72, blue: 0.44)

    private func makeSubstance(
        name: String = "Caffeine",
        tint: P3Color? = nil,
        offsetMinutes: Double = 0,
        onset: Double = 15,
        comeup: Double = 45,
        peak: Double = 150,
        offset: Double = 300,
        afterglow: Double? = nil,
        total: Double = 300,
    ) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: tint ?? pink,
            doseTimestamp: base.addingTimeInterval(offsetMinutes * 60),
            amount: 100,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: onset,
            comeupEndMinutes: comeup,
            peakEndMinutes: peak,
            offsetEndMinutes: offset,
            afterglowEndMinutes: afterglow,
            totalMinutes: total,
        )
    }

    @Test
    func `Single substance reports each current phase and its matching next boundary`() {
        let sub = makeSubstance(afterglow: 360, total: 360)

        let duringOnset = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: base.addingTimeInterval(5 * 60),
        )
        #expect(!duringOnset.isCompleted)
        #expect(duringOnset.currentPhase?.phase == .onset)
        #expect(duringOnset.nextTransition?.phase == .comeup)
        #expect(duringOnset.nextTransition?.date == base.addingTimeInterval(15 * 60))

        let duringComeup = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: base.addingTimeInterval(30 * 60),
        )
        #expect(duringComeup.currentPhase?.phase == .comeup)
        #expect(duringComeup.nextTransition?.phase == .peak)
        #expect(duringComeup.nextTransition?.date == base.addingTimeInterval(45 * 60))

        let duringPeak = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: base.addingTimeInterval(90 * 60),
        )
        #expect(duringPeak.currentPhase?.phase == .peak)
        #expect(duringPeak.nextTransition?.phase == .offset)
        #expect(duringPeak.nextTransition?.date == base.addingTimeInterval(150 * 60))

        let duringOffset = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: base.addingTimeInterval(200 * 60),
        )
        #expect(duringOffset.currentPhase?.phase == .offset)
        #expect(duringOffset.nextTransition?.phase == .afterglow)
        #expect(duringOffset.nextTransition?.date == base.addingTimeInterval(300 * 60))

        let duringAfterglow = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: base.addingTimeInterval(330 * 60),
        )
        #expect(duringAfterglow.currentPhase?.phase == .afterglow)
        #expect(duringAfterglow.nextTransition?.phase == .ended)
        #expect(duringAfterglow.nextTransition?.date == base.addingTimeInterval(360 * 60))
    }

    @Test
    func `Multi-substance snapshot prefers active rise or peak over an older winding-down curve`() {
        // Older curve is 240 min in (offset); newer curve is 25 min in (come-up, peaking in 20 min).
        let older = makeSubstance(name: "First", tint: pink, offsetMinutes: 0, onset: 15, comeup: 45, peak: 150, offset: 360, total: 360)
        let newer = makeSubstance(name: "Second", tint: amber, offsetMinutes: 215, onset: 10, comeup: 45, peak: 150, offset: 300, total: 300)
        let now = base.addingTimeInterval(240 * 60)

        let snapshot = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [older, newer], lastUpdated: now, asOf: now,
        )
        #expect(!snapshot.isCompleted)
        #expect(snapshot.currentPhase?.phase == .comeup)
        #expect(snapshot.currentPhase?.tint == amber)
        #expect(snapshot.nextTransition?.phase == .peak)
        #expect(snapshot.nextTransition?.tint == amber)
        #expect(snapshot.nextTransition?.date == base.addingTimeInterval(260 * 60))
    }

    @Test
    func `Equal-salience active phases break ties by the most recent dose`() {
        let earlier = makeSubstance(name: "Alpha", tint: pink, offsetMinutes: 0, onset: 10, comeup: 30, peak: 180, offset: 300, total: 300)
        let later = makeSubstance(name: "Beta", tint: amber, offsetMinutes: 60, onset: 10, comeup: 30, peak: 180, offset: 300, total: 300)
        let now = base.addingTimeInterval(100 * 60) // Both in peak.

        let current = LiveActivitySummary.currentPhase(in: [earlier, later], asOf: now)
        #expect(current?.phase == .peak)
        #expect(current?.tint == amber)
    }

    @Test
    func `Completed and empty states collapse cleanly with no current phase or transition`() {
        let sub = makeSubstance(onset: 10, comeup: 30, peak: 80, offset: 120, total: 120)
        let afterEnd = base.addingTimeInterval(121 * 60)

        let completed = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [sub], lastUpdated: base, asOf: afterEnd,
        )
        #expect(completed.isCompleted)
        #expect(completed.currentPhase == nil)
        #expect(completed.nextTransition == nil)
        #expect(completed.sessionSpan == base ..< sub.endDate)

        let empty = LiveActivitySummary.WatchStackSnapshot.make(
            substances: [], lastUpdated: base, asOf: base,
        )
        #expect(empty.isCompleted)
        #expect(empty.currentPhase == nil)
        #expect(empty.nextTransition == nil)
    }
}
