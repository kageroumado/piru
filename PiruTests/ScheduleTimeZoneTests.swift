import Foundation
import Testing
@testable import Piru

@Suite("Schedule Time Zone")
struct ScheduleTimeZoneTests {
    /// Dec 23, 2026 at 12:00 UTC — winter after British Columbia adopted permanent PDT (UTC-7) in March 2026.
    private static let winterPostBCChange = Date(timeIntervalSince1970: 1_798_027_200)

    /// Mar 8, 2026 at 06:00 UTC — US/Canada spring-forward day.
    private static let springForwardDay = Date(timeIntervalSince1970: 1_772_949_600)

    /// Nov 1, 2026 at 05:00 UTC — US fall-back day (BC stays UTC-7 while New York falls back to EST).
    private static let fallBackDay = Date(timeIntervalSince1970: 1_793_509_200)

    private func calendar(identifier: String) throws -> Calendar {
        let tz = try #require(TimeZone(identifier: identifier))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal
    }

    @Test
    func `ClockTime preserves 2:00 PM round-trip in BC permanent PDT (America/Vancouver)`() throws {
        let cal = try calendar(identifier: "America/Vancouver")
        // Verify permanent PDT is active in December 2026 (UTC-7 = -25,200s).
        #expect(cal.timeZone.secondsFromGMT(for: Self.winterPostBCChange) == -7 * 3_600)

        for targetMinutes in [0, 8 * 60 + 30, 14 * 60, 21 * 60 + 45, 23 * 60 + 59] {
            let date = ClockTime.date(targetMinutes, calendar: cal, now: Self.winterPostBCChange)
            let roundTripped = ClockTime.minutes(of: date, calendar: cal)
            #expect(roundTripped == targetMinutes)
        }
    }

    @Test
    func `ClockTime preserves wall-clock minutes across DST transitions and half-hour zones`() throws {
        let cases: [(zone: String, reference: Date)] = [
            ("America/Vancouver", Self.fallBackDay),
            ("America/New_York", Self.springForwardDay),
            ("America/New_York", Self.fallBackDay),
            ("Asia/Kolkata", Self.winterPostBCChange),
            ("Pacific/Auckland", Self.winterPostBCChange),
            ("Europe/Paris", Self.winterPostBCChange),
        ]

        for testCase in cases {
            let cal = try calendar(identifier: testCase.zone)
            for targetMinutes in [0, 9 * 60, 14 * 60, 22 * 60 + 15] {
                let date = ClockTime.date(targetMinutes, calendar: cal, now: testCase.reference)
                let roundTripped = ClockTime.minutes(of: date, calendar: cal)
                #expect(roundTripped == targetMinutes)
            }
        }
    }

    @Test
    func `Calendar reminder slot and MedTimeConsequence anchor to 2:00 PM in America/Vancouver`() throws {
        let cal = try calendar(identifier: "America/Vancouver")
        let journalDay = cal.journalDay(for: Self.winterPostBCChange, boundaryHour: 4)
        let twoPM = cal.date(ofSlot: 14 * 60, inJournalDay: journalDay, boundaryHour: 4)
        let parts = cal.dateComponents([.hour, .minute], from: twoPM)
        #expect(parts.hour == 14)
        #expect(parts.minute == 0)

        let consequence = MedTimeConsequence(
            onsetMinutes: 30,
            wearOffMinutes: 240,
            effectsEndMinutes: 360,
            affectsSleep: true,
        )
        let anchored = consequence.clockTimes(minutesOfDay: 14 * 60, on: Self.winterPostBCChange, calendar: cal)
        let onsetParts = cal.dateComponents([.hour, .minute], from: anchored.onset)
        let endParts = cal.dateComponents([.hour, .minute], from: anchored.effectsEnd)
        #expect(onsetParts.hour == 14 && onsetParts.minute == 30)
        #expect(endParts.hour == 20 && endParts.minute == 0)
    }

    @Test
    func `Fixed-offset fallback time zones round-trip wall-clock schedules cleanly`() throws {
        let fixed = try #require(TimeZone(secondsFromGMT: -7 * 3_600))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = fixed
        let date = ClockTime.date(14 * 60, calendar: cal, now: Self.winterPostBCChange)
        #expect(ClockTime.minutes(of: date, calendar: cal) == 14 * 60)
        // Must match the exact UTC instant of 2:00 PM in America/Vancouver (21:00 UTC).
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let utcParts = utc.dateComponents([.hour, .minute], from: date)
        #expect(utcParts.hour == 21 && utcParts.minute == 0)
    }
}
