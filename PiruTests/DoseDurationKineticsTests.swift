import Foundation
import Testing
@testable import Piru

@Suite("Dose duration flat-rate kinetics & effect curves")
struct DoseDurationKineticsTests {
    // MARK: - ZeroOrderCourse

    @Test
    func `ZeroOrderCourse sipping blunts peak compared to bolus`() {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 1.0, vmaxMgPerMin: 120, ka: 0.06)
        let bolusCourse = PKModel.ZeroOrderCourse(
            doses: [PKModel.ZeroOrderCourse.Dose(timestamp: t0, amountMg: 28_000)],
            kinetics: kinetics,
        )
        let sippedCourse = PKModel.ZeroOrderCourse(
            doses: [PKModel.ZeroOrderCourse.Dose(timestamp: t0, amountMg: 28_000, endTime: t0.addingTimeInterval(120 * 60))],
            kinetics: kinetics,
        )

        var bolusPeak = 0.0
        var sippedPeak = 0.0
        for minute in stride(from: 0.0, through: 360.0, by: 2.0) {
            let t = t0.addingTimeInterval(minute * 60)
            bolusPeak = max(bolusPeak, bolusCourse.content(at: t).circulatingMg)
            sippedPeak = max(sippedPeak, sippedCourse.content(at: t).circulatingMg)
        }

        #expect(sippedPeak < bolusPeak * 0.72)
        #expect(sippedPeak > 0)
        // Before consumption finishes, undelivered mass accounts for the remainder.
        let mid = sippedCourse.content(at: t0.addingTimeInterval(60 * 60))
        #expect(abs(mid.undeliveredMg - 14_000) < 1)
        #expect(mid.remainingMg == mid.circulatingMg + mid.unabsorbedMg + mid.undeliveredMg)
    }

    @Test
    func `ZeroOrderCourse slow sipping below Vmax never accumulates circulating BAC and empties gut promptly`() {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        // 12 g over 2 hours = 100 mg/min < 120 mg/min Vmax.
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 1.0, vmaxMgPerMin: 120, ka: 0.08)
        let subVmaxCourse = PKModel.ZeroOrderCourse(
            doses: [PKModel.ZeroOrderCourse.Dose(timestamp: t0, amountMg: 12_000, endTime: t0.addingTimeInterval(120 * 60))],
            kinetics: kinetics,
        )

        for minute in stride(from: 0.0, through: 180.0, by: 5.0) {
            let c = subVmaxCourse.content(at: t0.addingTimeInterval(minute * 60)).circulatingMg
            #expect(c == 0)
        }
        #expect(subVmaxCourse.circulationEnd == nil)
        #expect(subVmaxCourse.end != nil)

        // 18 g over 2 hours = 150 mg/min > 120 mg/min Vmax: modest BAC builds and clears shortly after finishing.
        let moderateCourse = PKModel.ZeroOrderCourse(
            doses: [PKModel.ZeroOrderCourse.Dose(timestamp: t0, amountMg: 18_000, endTime: t0.addingTimeInterval(120 * 60))],
            kinetics: kinetics,
        )
        let circEnd = moderateCourse.circulationEnd
        #expect(circEnd != nil)
        if let circEnd {
            #expect(circEnd.timeIntervalSince(t0) > 120 * 60)
            #expect(circEnd.timeIntervalSince(t0) < 200 * 60)
        }
    }

    @Test
    func `ZeroOrderCourse remainingMg is monotone non-increasing after all overlapping duration doses start`() {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 1.0, vmaxMgPerMin: 120, ka: 0.05)
        let course = PKModel.ZeroOrderCourse(
            doses: [
                PKModel.ZeroOrderCourse.Dose(timestamp: t0, amountMg: 14_000, endTime: t0.addingTimeInterval(60 * 60)),
                PKModel.ZeroOrderCourse.Dose(timestamp: t0.addingTimeInterval(30 * 60), amountMg: 14_000, endTime: t0.addingTimeInterval(90 * 60)),
            ],
            kinetics: kinetics,
        )

        // Before dose 2 starts at t = 30 min, remaining mass of dose 1 only decreases.
        var prevBefore = 14_000.0
        for minute in stride(from: 0.0, through: 25.0, by: 5.0) {
            let current = course.content(at: t0.addingTimeInterval(minute * 60)).remainingMg
            #expect(current <= prevBefore + 1e-6)
            prevBefore = current
        }

        // Once dose 2 starts at t = 30 min, combined remaining mass decreases monotonically to 0.
        var previous = course.content(at: t0.addingTimeInterval(30 * 60)).remainingMg
        #expect(previous > 20_000)
        for minute in stride(from: 35.0, through: 360.0, by: 5.0) {
            let current = course.content(at: t0.addingTimeInterval(minute * 60)).remainingMg
            #expect(current <= previous + 1e-6)
            previous = current
        }
        #expect(previous < 1)
    }

    // MARK: - DoseKinetics closed-form first-order convolution

    @Test
    func `DoseKinetics first-order flat-rate matches numerical micro-bolus sum`() {
        let ka = 0.04
        let halfLife = 180.0
        let ke = log(2.0) / halfLife
        let duration = 60.0
        let kinetics = DoseKinetics.immediate(
            ke: ke,
            ka: ka,
            consumptionDurationMinutes: duration,
        )

        let steps = 240
        let dt = duration / Double(steps)
        for t in [10.0, 30.0, 60.0, 90.0, 180.0, 360.0] {
            var riemann = 0.0
            for i in 0 ..< steps {
                let tau = (Double(i) + 0.5) * dt
                if t > tau {
                    riemann += PKModel.concentration(at: t - tau, ke: ke, ka: ka) * (dt / duration)
                }
            }
            let analytic = kinetics.concentration(at: t)
            #expect(abs(analytic - riemann) < 0.005, "Mismatch at t=\(t): analytic=\(analytic), riemann=\(riemann)")
        }

        // Fraction remaining starts at 1, decreases monotonically, and vanishes at long times.
        #expect(kinetics.fractionRemaining(at: 0) == 1)
        // Fraction in body excludes unconsumed portion during intake, then equals fractionRemaining after duration.
        #expect(kinetics.fractionInBody(at: 0) == 0)
        #expect(kinetics.fractionInBody(at: 15) > 0.2 && kinetics.fractionInBody(at: 15) < 0.26)
        #expect(abs(kinetics.fractionInBody(at: duration) - kinetics.fractionRemaining(at: duration)) < 1e-9)
        var prev = 1.0
        for t in stride(from: 5.0, through: 1_200.0, by: 15.0) {
            let f = kinetics.fractionRemaining(at: t)
            #expect(f <= prev + 1e-9)
            prev = f
        }
        #expect(prev < 0.03)
    }

    // MARK: - TimelineCurveModel & ActiveSubstanceState

    @Test
    func `TimelineCurveModel flat-rate convolution matches micro-dose stack`() {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        let duration = 60.0
        let convolved = ActiveSubstanceState(
            substanceName: "Caffeine",
            tint: P3Color(red: 0.4, green: 0.6, blue: 0.9),
            doseTimestamp: t0,
            amount: 160,
            unit: "mg",
            route: "Oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 45,
            peakEndMinutes: 150,
            offsetEndMinutes: 300,
            afterglowEndMinutes: nil,
            totalMinutes: 300,
            doseIntensity: 0.6,
            doseMagnitude: 1.0,
            consumptionDurationMinutes: duration,
        )

        let count = 24
        let step = duration / Double(count)
        let microDoses = (0 ..< count).map { idx in
            ActiveSubstanceState(
                substanceName: "Caffeine",
                tint: P3Color(red: 0.4, green: 0.6, blue: 0.9),
                doseTimestamp: t0.addingTimeInterval((Double(idx) + 0.5) * step * 60),
                amount: 160 / Double(count),
                unit: "mg",
                route: "Oral",
                onsetEndMinutes: 15,
                comeupEndMinutes: 45,
                peakEndMinutes: 150,
                offsetEndMinutes: 300,
                afterglowEndMinutes: nil,
                totalMinutes: 300,
                doseIntensity: 0.6,
                doseMagnitude: 1.0 / Double(count),
            )
        }

        for t in [15.0, 45.0, 75.0, 120.0, 200.0, 300.0] {
            let direct = TimelineCurveModel.intensity(at: t, for: convolved)
            let summed = microDoses.reduce(0.0) { acc, dose in
                let local = t - dose.doseTimestamp.timeIntervalSince(t0) / 60
                return acc + TimelineCurveModel.intensity(at: local, for: dose) / Double(count)
            }
            #expect(abs(direct - summed) < 0.025, "Mismatch at t=\(t): direct=\(direct), summed=\(summed)")
        }
    }

    @Test
    func `Short-acting compound over long duration blunts peak and preserves Codable round-trip`() throws {
        let t0 = Date(timeIntervalSince1970: 1_798_000_000)
        let bolus = ActiveSubstanceState(
            substanceName: "Ketamine",
            tint: P3Color(red: 0.6, green: 0.4, blue: 0.9),
            doseTimestamp: t0,
            amount: 100,
            unit: "mg",
            route: "Insufflated",
            onsetEndMinutes: 5,
            comeupEndMinutes: 15,
            peakEndMinutes: 40,
            offsetEndMinutes: 75,
            afterglowEndMinutes: nil,
            totalMinutes: 75,
            doseIntensity: 0.7,
            doseMagnitude: 1.0,
        )
        let spread = ActiveSubstanceState(
            substanceName: "Ketamine",
            tint: P3Color(red: 0.6, green: 0.4, blue: 0.9),
            doseTimestamp: t0,
            amount: 100,
            unit: "mg",
            route: "Insufflated",
            onsetEndMinutes: 5,
            comeupEndMinutes: 15,
            peakEndMinutes: 40,
            offsetEndMinutes: 75,
            afterglowEndMinutes: nil,
            totalMinutes: 75,
            doseIntensity: 0.7,
            doseMagnitude: 1.0,
            consumptionDurationMinutes: 90,
        )

        #expect(spread.totalMinutes > bolus.totalMinutes + 80)
        #expect(spread.onsetEndMinutes <= spread.comeupEndMinutes)
        #expect(spread.comeupEndMinutes <= spread.peakEndMinutes)
        #expect(spread.peakEndMinutes <= spread.totalMinutes)

        let bolusPeak = stride(from: 0.0, through: bolus.totalMinutes, by: 1.0)
            .map { TimelineCurveModel.intensity(at: $0, for: bolus) }.max() ?? 0
        let spreadPeak = stride(from: 0.0, through: spread.totalMinutes, by: 1.0)
            .map { TimelineCurveModel.intensity(at: $0, for: spread) }.max() ?? 0
        #expect(spreadPeak < bolusPeak * 0.75)

        let encoded = try JSONEncoder().encode(spread)
        let decoded = try JSONDecoder().decode(ActiveSubstanceState.self, from: encoded)
        #expect(decoded.consumptionDurationMinutes == 90)
        #expect(decoded.bolusAnchors == spread.bolusAnchors)
        #expect(decoded.totalMinutes == spread.totalMinutes)
    }

    // MARK: - EffectEngine flat-rate concentration

    @Test
    func `EffectEngine flat-rate intake conserves AUC and lowers Cmax`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let pharma = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(
            forNames: ["methylphenidate", "amphetamine", "Lisdexamfetamine"],
        )
        let mph = try #require(SubstanceModelDatabase.params(name: "methylphenidate", pharmacology: pharma["methylphenidate"]))
        let amp = try #require(SubstanceModelDatabase.params(name: "amphetamine", pharmacology: pharma["amphetamine"]))
        let ldx = try #require(SubstanceModelDatabase.params(name: "Lisdexamfetamine", pharmacology: pharma["Lisdexamfetamine"]))

        // Fast-route insufflation spread over 2h substantially blunts the rapid peak while conserving AUC.
        let bolusIns = EffectEngine.simulatePK(spec: amp, doses: [EffectDose(t: 0, mg: 20, route: .insufflation)], options: .init(tMax: 60))
        let spreadIns = EffectEngine.simulatePK(spec: amp, doses: [EffectDose(t: 0, mg: 20, route: .insufflation, durationHours: 2.0)], options: .init(tMax: 60))
        let aucBolusIns = bolusIns.cPlasmaNgMl.reduce(0, +)
        let aucSpreadIns = spreadIns.cPlasmaNgMl.reduce(0, +)
        #expect((spreadIns.cPlasmaNgMl.max() ?? 0) < (bolusIns.cPlasmaNgMl.max() ?? 0) * 0.85)
        #expect(abs(aucSpreadIns / aucBolusIns - 1.0) < 0.02)

        // Oral IR spread over 4h lowers Cmax while conserving AUC.
        let bolusIR = EffectEngine.simulatePK(spec: mph, doses: [EffectDose(t: 0, mg: 30)], options: .init(tMax: 36))
        let spreadIR = EffectEngine.simulatePK(spec: mph, doses: [EffectDose(t: 0, mg: 30, durationHours: 4.0)], options: .init(tMax: 36))
        let aucBolusIR = bolusIR.cPlasmaNgMl.reduce(0, +)
        let aucSpreadIR = spreadIR.cPlasmaNgMl.reduce(0, +)
        #expect((spreadIR.cPlasmaNgMl.max() ?? 0) < (bolusIR.cPlasmaNgMl.max() ?? 0) * 0.88)
        #expect(abs(aucSpreadIR / aucBolusIR - 1.0) < 0.02)

        // Prodrug LDX spread over 3h strictly lowers Cmax while conserving AUC.
        let bolusProdrug = EffectEngine.simulatePK(spec: ldx, doses: [EffectDose(t: 0, mg: 50)], options: .init(tMax: 72))
        let spreadProdrug = EffectEngine.simulatePK(spec: ldx, doses: [EffectDose(t: 0, mg: 50, durationHours: 3.0)], options: .init(tMax: 72))
        let aucBolusP = bolusProdrug.cPlasmaNgMl.reduce(0, +)
        let aucSpreadP = spreadProdrug.cPlasmaNgMl.reduce(0, +)
        #expect((spreadProdrug.cPlasmaNgMl.max() ?? 0) < (bolusProdrug.cPlasmaNgMl.max() ?? 0))
        #expect(abs(aucSpreadP / aucBolusP - 1.0) < 0.02)
    }
}
