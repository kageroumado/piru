import Foundation
import Testing
@testable import Piru

/// Body-load mode scales each substance's curves to its stacked peak. The
/// peak leaves out the doses whose tail no longer reaches the moment it is
/// read at; these pin it to the sum of every earlier dose.
@Suite("Timeline stacked peak")
struct TimelineStackedPeakTests {
    /// Every dose taken before each dose's peak, summed there: the peak the
    /// cut stands in for.
    private func oracle(_ doses: [StripBodyLoadCurves.PKDose]) -> Double {
        var peak = 0.0
        for anchor in doses {
            let t = anchor.timestamp.addingTimeInterval(anchor.kinetics.peakMinutes * 60)
            var conc = 0.0
            for item in doses {
                let elapsed = t.timeIntervalSince(item.timestamp) / 60
                if elapsed >= 0 {
                    conc += item.weight * item.kinetics.concentration(at: elapsed)
                }
            }
            peak = max(peak, conc)
        }
        return peak
    }

    private func doses(halfLifeMinutes: Double, everyHours: Double, count: Int) -> [StripBodyLoadCurves.PKDose] {
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLifeMinutes)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return (0 ..< count).map { index in
            // Amounts that wander, so the peak is not the last dose's.
            let weight = 1 + Double((index * 37) % 11) / 4
            let kinetics = index.isMultiple(of: 5)
                ? DoseKinetics.immediate(ke: ke, ka: ke / 2)
                : DoseKinetics.immediate(ke: ke, ka: PKModel.defaultKa(ke: ke))
            return StripBodyLoadCurves.PKDose(
                timestamp: origin.addingTimeInterval(Double(index) * everyHours * 3_600), weight: weight, kinetics: kinetics,
            )
        }
    }

    @Test(arguments: [(90.0, 6.0), (240.0, 4.0), (1_440.0, 24.0), (5_760.0, 24.0)] as [(Double, Double)])
    func `The stacked peak agrees with the sum of every earlier dose`(halfLife: Double, everyHours: Double) {
        let doses = doses(halfLifeMinutes: halfLife, everyHours: everyHours, count: 300)
        let full = oracle(doses)
        let cut = StripBodyLoadCurves.stackedPeak(of: doses)
        #expect(full > 0)
        #expect(cut <= full)
        #expect(abs(cut - full) <= full * 0.001, "t½ \(halfLife) min: \(cut) vs \(full)")
    }

    @Test
    func `A lone dose's peak is its own`() {
        let doses = doses(halfLifeMinutes: 120, everyHours: 1, count: 1)
        #expect(StripBodyLoadCurves.stackedPeak(of: doses) == oracle(doses))
        #expect(StripBodyLoadCurves.stackedPeak(of: []) == 0)
    }
}
