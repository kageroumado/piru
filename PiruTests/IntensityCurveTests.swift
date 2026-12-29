import Foundation
import Testing
@testable import Piru

/// ``TimelineCurveModel/IntensityCurve`` fits a dose's curve once and reads
/// it per sample. These pin it, sample for sample, to the intensity worked
/// out from scratch at every minute.
@Suite("IntensityCurve")
struct IntensityCurveTests {
    private static let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 0.9, vmaxMgPerMin: 130, ka: 0.05)
    private static let course = EffectCourse(
        points: [
            .init(minutes: 30, effect: 0.55),
            .init(minutes: 75, effect: 1),
            .init(minutes: 150, effect: 0.7),
            .init(minutes: 300, effect: 0.25),
        ],
        fallSigma: 90,
        fallExponent: 2,
    )

    private func state(
        amount: Double = 20,
        unit: String = "mg",
        tachyphylaxis: Double = 0,
        zeroOrder: PKModel.ZeroOrderKinetics? = nil,
        course: EffectCourse? = nil,
        consumption: Double? = nil,
        spreads: Bool = false,
    ) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: "Fixture",
            tint: P3Color(red: 0.5, green: 0.4, blue: 0.9),
            doseTimestamp: Date(timeIntervalSince1970: 0),
            amount: amount,
            unit: unit,
            route: "oral",
            onsetEndMinutes: 20,
            comeupEndMinutes: 45,
            peakEndMinutes: 120,
            offsetEndMinutes: 300,
            afterglowEndMinutes: nil,
            totalMinutes: 330,
            tachyphylaxis: tachyphylaxis,
            zeroOrder: zeroOrder,
            comeupSpreadMinutes: spreads ? 15 : nil,
            peakSpreadMinutes: spreads ? 40 : nil,
            offsetSpreadMinutes: spreads ? 60 : nil,
            effectCourse: course,
            consumptionDurationMinutes: consumption,
        )
    }

    /// The intensity worked out from scratch at `minutes`: each branch's
    /// curve fitted, and its peak found, at the sample itself.
    private func fromScratch(at minutes: Double, for s: ActiveSubstanceState) -> Double {
        guard minutes >= 0 else { return 0 }
        let duration = s.consumptionDurationMinutes ?? 0
        if let (kinetics, doseMg) = TimelineCurveModel.zeroOrderKinetics(for: s) {
            if duration > 0 {
                let peakT = PKModel.ZeroOrderCourse.singleDosePeakMinutes(
                    doseMg: doseMg, kinetics: kinetics, consumptionDurationMinutes: duration,
                )
                let origin = Date(timeIntervalSinceReferenceDate: 0)
                func content(_ at: Double) -> Double {
                    PKModel.ZeroOrderCourse(
                        doses: [.init(timestamp: origin, amountMg: doseMg, endTime: origin.addingTimeInterval(duration * 60))],
                        kinetics: kinetics,
                    ).content(at: origin.addingTimeInterval(at * 60)).circulatingMg
                }
                if peakT > 0, content(peakT) > 0 {
                    return min(1, max(0, content(minutes) / content(peakT)))
                }
            } else if let shape = PKModel.zeroOrderShape(doseMg: doseMg, at: minutes, kinetics: kinetics) {
                return shape
            }
        }
        if duration > 0 {
            let steps = TimelineCurveModel.convolutionSteps(for: duration)
            let step = duration / Double(steps)
            var sum = 0.0
            for k in 0 ..< steps {
                let u = minutes - (Double(k) + 0.5) * step
                guard u > 0 else { continue }
                if let course = s.effectCourse {
                    sum += course.value(at: u)
                    continue
                }
                let anchors = s.bolusAnchors ?? TimelineCurveModel.CurveAnchors(
                    onsetEnd: s.onsetEndMinutes, comeupEnd: s.comeupEndMinutes,
                    peakEnd: s.peakEndMinutes, offsetEnd: s.offsetEndMinutes,
                )
                let shape = TimelineCurveModel.EffectCurveParams(anchors: anchors, peakSpreadMinutes: s.peakSpreadMinutes).value(at: u)
                if shape > 0 {
                    sum += shape * TimelineCurveModel.toleranceGate(
                        at: u, peakEnd: anchors.peakEnd, total: s.bolusTotalMinutes ?? s.totalMinutes, tachyphylaxis: s.tachyphylaxis,
                    )
                }
            }
            return sum / Double(steps)
        }
        let shape = TimelineCurveModel.effectShape(at: minutes, for: s)
        guard shape > 0 else { return 0 }
        return shape * TimelineCurveModel.toleranceGate(at: minutes, for: s)
    }

    @Test
    func `A fitted curve reads every sample the from-scratch intensity does`() {
        let fixtures: [(String, ActiveSubstanceState)] = [
            ("bell", state()),
            ("bell with tolerance and spreads", state(tachyphylaxis: 0.35, spreads: true)),
            ("bell taken over 45 min", state(tachyphylaxis: 0.2, consumption: 45)),
            ("measured course", state(course: Self.course)),
            ("measured course over 90 min", state(course: Self.course, consumption: 90)),
            ("zero-order", state(amount: 28, unit: "g", zeroOrder: Self.kinetics)),
            ("zero-order over an hour", state(amount: 42, unit: "g", zeroOrder: Self.kinetics, consumption: 60)),
            ("zero-order too small to peak", state(amount: 1, unit: "mg", zeroOrder: Self.kinetics)),
        ]
        for (name, fixture) in fixtures {
            let curve = TimelineCurveModel.IntensityCurve(for: fixture)
            var mismatches = 0
            for step in -4 ... 1_200 {
                let minutes = Double(step) * 0.75
                if curve.value(at: minutes) != fromScratch(at: minutes, for: fixture) { mismatches += 1 }
            }
            #expect(mismatches == 0, "\(name)")
            #expect(TimelineCurveModel.intensity(at: 90, for: fixture) == fromScratch(at: 90, for: fixture), "\(name)")
        }
    }

    @Test
    func `A stack reads the same with the curves fitted once`() {
        let earliest = Date(timeIntervalSince1970: 0)
        let group = [state(), state(tachyphylaxis: 0.3, consumption: 30), state(course: Self.course)]
        let curves = group.map(TimelineCurveModel.IntensityCurve.init(for:))
        for step in 0 ... 400 {
            let minutes = Double(step) * 1.5
            let fitted = TimelineCurveModel.stackedIntensity(
                atGlobalMinutes: minutes, group: group, course: nil, curves: curves, earliestDose: earliest,
            )
            var sum = 0.0
            for dose in group {
                sum += dose.doseMagnitude * fromScratch(at: minutes - dose.doseTimestamp.timeIntervalSince(earliest) / 60, for: dose)
            }
            #expect(fitted == TimelineCurveModel.hill(sum))
        }
    }
}
