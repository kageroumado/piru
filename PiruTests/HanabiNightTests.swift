import Foundation
import Testing
@testable import Piru

/// The Hanabi skin's night keeps the clock (`HanabiScene.swift`).
@Suite("Hanabi's night")
struct HanabiNightTests {
    @Test
    func `The hour strikes: it builds in the last seconds before, holds, and dies away`() {
        #expect(HanabiNight.strike(intoHour: 0) == 1)
        #expect(HanabiNight.strike(intoHour: HanabiNight.hold) == 1)
        #expect(HanabiNight.strike(intoHour: 1_800) == 0)
        #expect(HanabiNight.strike(intoHour: 3_600 - HanabiNight.build - 1) == 0)
        var last = 0.0
        for second in stride(from: 3_600 - HanabiNight.build, through: 3_600, by: 1) {
            let now = HanabiNight.strike(intoHour: second)
            #expect(now >= last)
            last = now
        }
        #expect(last == 1)
        last = 1
        for second in stride(from: HanabiNight.hold, through: HanabiNight.hold + HanabiNight.fall, by: 1) {
            let now = HanabiNight.strike(intoHour: second)
            #expect(now <= last)
            last = now
        }
        #expect(last == 0)
        // A salvo lit before the hour asks about a moment before it.
        #expect(HanabiNight.strike(intoHour: -1_800) == 0)
        #expect(HanabiNight.strike(intoHour: -1) > 0.99)
    }

    @Test
    func `Some barrio is always at it, and the valley is never more than fully roused`() {
        for step in 0 ..< 7_200 {
            let second = Double(step) * 0.5
            let fervor = HanabiNight.fervor(intoHour: second, time: 800_000_000 + second)
            #expect(fervor >= HanabiNight.idle - 1e-9 && fervor <= 1 + 1e-9)
        }
        #expect(HanabiNight.fervor(intoHour: 30, time: 123) == 1)
        #expect(HanabiNight.fervor(intoHour: 1_800, time: 123) <= HanabiNight.idle + HanabiNight.swell)
    }

    @Test
    func `On the Alborada itself it does not let up for two hours`() throws {
        var parts = DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 47)
        let night = try #require(Calendar.current.date(from: parts))
        #expect(HanabiNight.isAlborada(SceneClock(date: night)))
        #expect(HanabiNight.fervor(intoHour: 47 * 60, time: 0, alborada: true) == 1)
        parts.hour = 2
        #expect(try !HanabiNight.isAlborada(SceneClock(date: #require(Calendar.current.date(from: parts)))))
        parts = DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 59)
        #expect(try !HanabiNight.isAlborada(SceneClock(date: #require(Calendar.current.date(from: parts)))))
        parts = DateComponents(year: 2026, month: 12, day: 2, hour: 0, minute: 30)
        #expect(try !HanabiNight.isAlborada(SceneClock(date: #require(Calendar.current.date(from: parts)))))
    }

    @Test
    func `The scene's clock gives the seconds into the hour`() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 9, hour: 21, minute: 14, second: 30)))
        let into = HanabiNight.intoHour(clock: SceneClock(date: date), time: date.timeIntervalSinceReferenceDate)
        #expect(abs(into - (14 * 60 + 30)) < 1e-6)
    }

    @Test
    func `Shells from the street: one or none on a quiet beat, three together at the strike`() {
        #expect(HanabiNight.shells(fervor: 1, roll: 0.99) == 3)
        #expect(HanabiNight.shells(fervor: 0.75, roll: 0.99) == 2)
        #expect(HanabiNight.shells(fervor: HanabiNight.idle, roll: 0) == 1)
        #expect(HanabiNight.shells(fervor: HanabiNight.idle, roll: 0.99) == 0)
    }

    @Test
    func `The hillside is laid out once, inside its slope, and thick with lamps`() {
        let lamps = HanabiValley.lamps
        #expect(lamps.count > 1_500 && lamps.count < 2_800)
        #expect(lamps.allSatisfy { $0.u >= 0 && $0.u <= 1 && $0.v > 0 && $0.v < 1 })
        #expect(lamps.allSatisfy { $0.kind >= 0 && $0.kind < 3 && $0.phase >= 0 && $0.phase < HanabiValley.phases })
        #expect(lamps.allSatisfy { $0.size > 0.3 && $0.size < 2.2 })
    }

    @Test
    func `No one builds at the very ridge or in a ravine, and the powder goes up only where people live`() {
        for step in 0 ... 20 {
            #expect(HanabiValley.density(u: Double(step) / 20, v: 0.015) == 0)
        }
        // The middle ravine, where it crosses the middle of the slope.
        #expect(HanabiValley.density(u: 0.541, v: 0.5) < 0.15)
        #expect(HanabiValley.density(u: 0.45, v: 0.5) > 0.6)
        #expect(HanabiValley.barrios.count == 46)
        #expect(HanabiValley.barrios.allSatisfy { HanabiValley.density(u: $0.u, v: $0.v) > 0.4 })
        #expect(HanabiValley.barrios.allSatisfy { $0.period >= 2.4 && $0.period <= 5.2 })
    }

    @Test
    func `The near ridge stands below a large title and above the far one's foot`() {
        for step in 0 ... 40 {
            let u = Double(step) / 40
            #expect(HanabiValley.ridge(u) > 0.15 && HanabiValley.ridge(u) < 0.30)
        }
        // The mountain across the valley shows on the right and is hidden on the left.
        #expect(HanabiValley.farRidge(0.9) < HanabiValley.ridge(0.9))
        #expect(HanabiValley.farRidge(0.2) > HanabiValley.ridge(0.2))
    }
}
