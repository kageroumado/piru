import Foundation
import Testing
@testable import Piru

@Suite("CaffeineBedtimeEstimate")
struct CaffeineBedtimeEstimateTests {
    private static var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return cal
    }

    /// 2026-12-25 14:00 UTC
    private static func utcDate(year: Int = 2026, month: Int = 12, day: Int = 25, hour: Int, minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date.now
    }

    // MARK: - Next bedtime resolution

    @Test
    func `nextBedtime resolves same-day evening bedtime and rolls past-midnight bedtimes to tomorrow`() {
        let cal = Self.utcCalendar
        let afternoon = Self.utcDate(hour: 14, minute: 0)
        // 23:00 bedtime from 14:00 → same day 23:00 (9h ahead)
        let evening = CaffeineBedtimeEstimate.nextBedtime(after: afternoon, bedtimeMinutes: 23 * 60, calendar: cal)
        #expect(evening == Self.utcDate(hour: 23, minute: 0))

        // 01:00 bedtime from 21:00 → next day 01:00 (4h ahead)
        let lateEvening = Self.utcDate(hour: 21, minute: 0)
        let afterMidnight = CaffeineBedtimeEstimate.nextBedtime(after: lateEvening, bedtimeMinutes: 60, calendar: cal)
        #expect(afterMidnight == Self.utcDate(day: 26, hour: 1, minute: 0))

        // 23:00 bedtime from 23:30 → next day 23:00
        let pastBedtime = Self.utcDate(hour: 23, minute: 30)
        let nextNight = CaffeineBedtimeEstimate.nextBedtime(after: pastBedtime, bedtimeMinutes: 23 * 60, calendar: cal)
        #expect(nextNight == Self.utcDate(day: 26, hour: 23, minute: 0))
    }

    // MARK: - Pure kinetic calculation

    @Test
    func `Single dose decays according to resolved half-life and computes exact bedtime mg and threshold times`() throws {
        let cal = Self.utcCalendar
        let halfLife = 300.0 // 5 hours
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLife)
        let ka = PKModel.estimateKa(timeToPeak: 45, ke: ke)
        let kinetics = DoseKinetics.immediate(ke: ke, ka: ka)

        let doseTime = Self.utcDate(hour: 13, minute: 0) // 13:00
        let now = Self.utcDate(hour: 18, minute: 0) // 18:00 (1 half-life later)
        let estimate = try #require(CaffeineBedtimeEstimate.compute(
            doses: [.init(amountMg: 200, timestamp: doseTime, kinetics: kinetics)],
            halfLifeMinutes: halfLife,
            bedtimeMinutes: 23 * 60, // 23:00 (2 half-lives after dose)
            now: now,
            calendar: cal,
        ))

        #expect(estimate.todayIntakeMg == 200)
        #expect(estimate.bedtime == Self.utcDate(hour: 23, minute: 0))
        // ~1 half-life after dose (with fast oral absorption ka): slightly above 100 mg
        #expect(estimate.currentRemainingMg > 95 && estimate.currentRemainingMg < 120)
        // ~2 half-lives after dose (10h): roughly 50–60 mg remaining
        #expect(estimate.remainingAtBedtimeMg > 48 && estimate.remainingAtBedtimeMg < 65)
        #expect(abs(estimate.percentRemainingAtBedtime - (estimate.remainingAtBedtimeMg / 200 * 100)) < 0.01)

        // Thresholds: must drop below 50 mg before dropping below 25 mg
        #expect(!estimate.isAlreadyBelow50Mg)
        #expect(!estimate.isAlreadyBelow25Mg)
        let t50 = try #require(estimate.timeBelow50Mg)
        let t25 = try #require(estimate.timeBelow25Mg)
        #expect(t50 > now)
        #expect(t25 > t50)
        // Roughly 1 half-life (5h) between 50 mg and 25 mg
        #expect(abs(t25.timeIntervalSince(t50) / 3_600 - 5.0) < 0.25)

        // Curve spans through bedtime + 6h and includes the bedtime anchor
        let first = try #require(estimate.curvePoints.first)
        let last = try #require(estimate.curvePoints.last)
        #expect(first.date <= now)
        #expect(abs(last.date.timeIntervalSince(estimate.bedtime.addingTimeInterval(6 * 3_600))) < 1)
        #expect(estimate.curvePoints.contains { abs($0.date.timeIntervalSince(estimate.bedtime)) < 1 })
    }

    @Test
    func `Multiple caffeine doses superpose and small doses report already below 50 mg`() throws {
        let cal = Self.utcCalendar
        let halfLife = 300.0
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLife)
        let kinetics = DoseKinetics.immediate(ke: ke, ka: PKModel.defaultKa(ke: ke))

        let now = Self.utcDate(hour: 19, minute: 0)
        let doses = [
            CaffeineBedtimeEstimate.Dose(amountMg: 95, timestamp: Self.utcDate(hour: 8, minute: 30), kinetics: kinetics),
            CaffeineBedtimeEstimate.Dose(amountMg: 80, timestamp: Self.utcDate(hour: 14, minute: 0), kinetics: kinetics),
            CaffeineBedtimeEstimate.Dose(amountMg: 33, timestamp: Self.utcDate(hour: 17, minute: 0), kinetics: kinetics),
        ]
        let combined = try #require(CaffeineBedtimeEstimate.compute(
            doses: doses,
            halfLifeMinutes: halfLife,
            bedtimeMinutes: 23 * 60,
            now: now,
            calendar: cal,
        ))
        #expect(abs(combined.todayIntakeMg - 208) < 1e-6)
        #expect(combined.remainingAtBedtimeMg < combined.currentRemainingMg)
        #expect(combined.remainingAtBedtimeMg > 20)

        let light = try #require(CaffeineBedtimeEstimate.compute(
            doses: [.init(amountMg: 33, timestamp: Self.utcDate(hour: 18, minute: 0), kinetics: kinetics)],
            halfLifeMinutes: halfLife,
            bedtimeMinutes: 23 * 60,
            now: now,
            calendar: cal,
        ))
        #expect(light.isAlreadyBelow50Mg)
        #expect(light.timeBelow50Mg == nil)
        #expect(!light.isAlreadyBelow25Mg)
        #expect(light.timeBelow25Mg != nil)
    }

    @Test
    func `Cleared caffeine returns nil`() {
        let cal = Self.utcCalendar
        let halfLife = 300.0
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLife)
        let kinetics = DoseKinetics.immediate(ke: ke, ka: PKModel.defaultKa(ke: ke))

        let oldDose = Self.utcDate(day: 20, hour: 8, minute: 0)
        let now = Self.utcDate(day: 25, hour: 14, minute: 0)
        let result = CaffeineBedtimeEstimate.compute(
            doses: [.init(amountMg: 100, timestamp: oldDose, kinetics: kinetics)],
            halfLifeMinutes: halfLife,
            bedtimeMinutes: 23 * 60,
            now: now,
            calendar: cal,
        )
        #expect(result == nil)
    }

    // MARK: - Bundled DB integration

    @Test
    @MainActor
    func `Bundled DB resolves Caffeine PK for DoseEntry list and ignores non-caffeine entries`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let cal = Self.utcCalendar
        let now = Self.utcDate(hour: 19, minute: 0)
        let entries = [
            DoseEntry(substance: "Caffeine", amount: 80, unit: "mg", route: .oral, timestamp: Self.utcDate(hour: 15, minute: 0)),
            DoseEntry(substance: "Caffeine", amount: 160, unit: "mg", route: .oral, timestamp: Self.utcDate(hour: 18, minute: 0)),
            DoseEntry(substance: "Ibuprofen", amount: 400, unit: "mg", route: .oral, timestamp: Self.utcDate(hour: 18, minute: 0)),
        ]
        let estimate = try #require(CaffeineBedtimeEstimate.from(
            entries: entries,
            bedtimeMinutes: 23 * 60,
            now: now,
            calendar: cal,
        ))
        #expect(abs(estimate.halfLifeMinutes - 300) < 60)
        #expect(abs(estimate.todayIntakeMg - 240) < 1e-6)
        #expect(estimate.remainingAtBedtimeMg > 80 && estimate.remainingAtBedtimeMg < 160)
        #expect(estimate.percentRemainingAtBedtime > 30 && estimate.percentRemainingAtBedtime < 70)
    }
}
