import Foundation
import Testing
@testable import Piru

@Suite("Dose time presets")
struct DoseTimePresetsTests {
    @Test
    func `parse reads a comma-joined list`() {
        #expect(DoseTimeDefaults.parse("15,30,60,120") == [15, 30, 60, 120])
    }

    @Test
    func `parse preserves user order rather than sorting`() {
        #expect(DoseTimeDefaults.parse("60,15,300") == [60, 15, 300])
    }

    @Test
    func `parse tolerates whitespace`() {
        #expect(DoseTimeDefaults.parse(" 15 , 30 ,60 ") == [15, 30, 60])
    }

    @Test
    func `parse falls back to defaults for empty or garbled input`() {
        #expect(DoseTimeDefaults.parse("") == DoseTimeDefaults.defaultChoices)
        #expect(DoseTimeDefaults.parse("abc,,-") == DoseTimeDefaults.defaultChoices)
    }

    @Test
    func `parse drops out-of-range values`() {
        // 0 and 2000 (> 24h) are out of range; 45 survives.
        #expect(DoseTimeDefaults.parse("0,45,2000") == [45])
    }

    @Test
    func `format round-trips through parse`() {
        let choices = [10, 90, 600]
        #expect(DoseTimeDefaults.parse(DoseTimeDefaults.format(choices)) == choices)
    }

    @Test
    func `defaultRaw matches defaultChoices`() {
        #expect(DoseTimeDefaults.parse(DoseTimeDefaults.defaultRaw) == DoseTimeDefaults.defaultChoices)
    }

    @Test
    func `offsetLabel reads whole hours as hours, mixed values as hours and minutes, a full day as a day`() {
        #expect(TrayTime.offsetLabel(minutes: 30) == "30 min ago")
        #expect(TrayTime.offsetLabel(minutes: 60) == "1h ago")
        #expect(TrayTime.offsetLabel(minutes: 120) == "2h ago")
        // 90 min must not round down to a wrong "1h ago".
        #expect(TrayTime.offsetLabel(minutes: 90) == "1h 30m ago")
        #expect(TrayTime.offsetLabel(minutes: 1_439) == "23h 59m ago")
        #expect(TrayTime.offsetLabel(minutes: 1_440) == "1 day ago")
    }

    @Test
    func `parseDurations reads anchors, deduplicates, and honors empty sentinel`() {
        let parsed = DoseTimeDefaults.parseDurations("30,-45,120,30,+60,-45")
        #expect(parsed == [
            DoseTimeDefaults.DurationChoice(minutes: 30, anchor: .startingNow),
            DoseTimeDefaults.DurationChoice(minutes: 45, anchor: .endingNow),
            DoseTimeDefaults.DurationChoice(minutes: 120, anchor: .startingNow),
            DoseTimeDefaults.DurationChoice(minutes: 60, anchor: .startingNow),
        ])
        #expect(DoseTimeDefaults.parseDurations(DoseTimeDefaults.emptyDurationsSentinel).isEmpty)
        #expect(DoseTimeDefaults.formatDurations([]) == DoseTimeDefaults.emptyDurationsSentinel)
        #expect(DoseTimeDefaults.parseDurations("bad,0,2000") == DoseTimeDefaults.defaultDurationChoices)
        #expect(DoseTimeDefaults.parseDurations(DoseTimeDefaults.formatDurations(parsed)) == parsed)
    }

    @Test
    func `next, over, and overLast labels format cleanly`() {
        #expect(TrayTime.nextLabel(minutes: 30) == "Next 30 min")
        #expect(TrayTime.nextLabel(minutes: 60) == "Next 1h")
        #expect(TrayTime.nextLabel(minutes: 90) == "Next 1h 30m")
        #expect(TrayTime.nextLabel(minutes: 1_440) == "Next 1 day")

        #expect(TrayTime.overLabel(minutes: 30) == "Over 30 min")
        #expect(TrayTime.overLabel(minutes: 60) == "Over 1h")
        #expect(TrayTime.overLabel(minutes: 90) == "Over 1h 30m")
        #expect(TrayTime.overLabel(minutes: 1_440) == "Over 1 day")

        #expect(TrayTime.overLastLabel(minutes: 30) == "Last 30 min")
        #expect(TrayTime.overLastLabel(minutes: 60) == "Last 1h")
        #expect(TrayTime.overLastLabel(minutes: 90) == "Last 1h 30m")
        #expect(TrayTime.overLastLabel(minutes: 1_440) == "Last 1 day")
    }

    @Test
    func `TrayTime resolvedSpan snapshots start and end atomically`() {
        let anchor = Date(timeIntervalSince1970: 1_798_080_000)

        let overSpan = TrayTime.over(minutes: 30).resolvedSpan(now: anchor)
        #expect(overSpan.start == anchor)
        #expect(overSpan.end == anchor.addingTimeInterval(1_800))

        let lastSpan = TrayTime.overLast(minutes: 45).resolvedSpan(now: anchor)
        #expect(lastSpan.start == anchor.addingTimeInterval(-2_700))
        #expect(lastSpan.end == anchor)

        let rangeSpan = TrayTime.range(start: anchor, end: anchor.addingTimeInterval(3_600)).resolvedSpan(now: anchor)
        #expect(rangeSpan.start == anchor)
        #expect(rangeSpan.end == anchor.addingTimeInterval(3_600))

        let invalidRange = TrayTime.range(start: anchor, end: anchor).resolvedSpan(now: anchor)
        #expect(invalidRange.end == nil)
    }
}
