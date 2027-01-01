import Foundation
import Testing
@testable import Piru

/// The pure off-main body-load sampler behind the Insights "in your body over
/// time" graph. Operates on plain `Sendable` inputs (no SwiftData), so it tests
/// in isolation.
@Suite("BodyLevelsSampler")
struct BodyLevelsSamplerTests {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    /// One dose's `(ke, ka)` from a half-life, matching how the plan resolves it.
    private func rateConstants(halfLifeMinutes: Double) -> (ke: Double, ka: Double) {
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLifeMinutes)
        return (ke, PKModel.defaultKa(ke: ke))
    }

    private func dates(from start: Date, count: Int, stepMinutes: Double) -> [Date] {
        (0 ..< count).map { start.addingTimeInterval(Double($0) * stepMinutes * 60) }
    }

    @Test
    func `Body load is zero before the dose lands`() {
        let (ke, ka) = rateConstants(halfLifeMinutes: 180)
        // Dose at index 5; sample the whole span.
        let grid = dates(from: base, count: 20, stepMinutes: 30)
        let dose = BodyLoadDose(seriesIndex: 0, amount: 100, timestamp: grid[5], kinetics: .immediate(ke: ke, ka: ka))
        let out = BodyLevelsManager.sample(doses: [dose], dates: grid, seriesCount: 1)
        for i in 0 ..< 5 {
            #expect(out[0][i] == 0)
        }
        #expect(out[0][5] >= 0) // absorption may still be ~0 exactly at t=0
        #expect(out[0][8] > 0) // definitely circulating a bit later
    }

    @Test
    func `Body load decays monotonically well after the peak`() throws {
        let (ke, ka) = rateConstants(halfLifeMinutes: 120)
        let grid = dates(from: base, count: 60, stepMinutes: 15)
        let dose = BodyLoadDose(seriesIndex: 0, amount: 50, timestamp: grid[0], kinetics: .immediate(ke: ke, ka: ka))
        let out = BodyLevelsManager.sample(doses: [dose], dates: grid, seriesCount: 1)[0]
        // Peak is early (fast absorption); from a few hours out it only falls.
        let tail = Array(out[16...])
        for i in 1 ..< tail.count {
            #expect(tail[i] <= tail[i - 1] + 1e-9)
        }
        #expect(try #require(tail.last) < #require(tail.first))
    }

    @Test
    func `Repeated dosing accumulates only for a long half-life`() {
        // Two doses 24 h apart; sample just before the second dose.
        let day: Double = 24 * 60
        let grid = [base, base.addingTimeInterval((day - 1) * 60), base.addingTimeInterval(day * 60)]

        // Short t½ (3 h): fully cleared by 24 h, so the trough before dose 2 ≈ 0.
        let short = rateConstants(halfLifeMinutes: 180)
        let shortDoses = [
            BodyLoadDose(seriesIndex: 0, amount: 10, timestamp: grid[0], kinetics: .immediate(ke: short.ke, ka: short.ka)),
            BodyLoadDose(seriesIndex: 0, amount: 10, timestamp: grid[2], kinetics: .immediate(ke: short.ke, ka: short.ka)),
        ]
        let shortTrough = BodyLevelsManager.sample(doses: shortDoses, dates: grid, seriesCount: 1)[0][1]
        #expect(shortTrough < 0.5)

        // Long t½ (48 h): still substantially present at 24 h → visible carryover.
        let long = rateConstants(halfLifeMinutes: 48 * 60)
        let longDoses = [
            BodyLoadDose(seriesIndex: 0, amount: 10, timestamp: grid[0], kinetics: .immediate(ke: long.ke, ka: long.ka)),
            BodyLoadDose(seriesIndex: 0, amount: 10, timestamp: grid[2], kinetics: .immediate(ke: long.ke, ka: long.ka)),
        ]
        let longTrough = BodyLevelsManager.sample(doses: longDoses, dates: grid, seriesCount: 1)[0][1]
        #expect(longTrough > shortTrough)
        #expect(longTrough > 5) // more than half of one 10-unit dose still there
    }

    @Test
    func `Distinct series accumulate independently`() {
        let (ke, ka) = rateConstants(halfLifeMinutes: 240)
        let grid = dates(from: base, count: 10, stepMinutes: 60)
        let doses = [
            BodyLoadDose(seriesIndex: 0, amount: 100, timestamp: grid[0], kinetics: .immediate(ke: ke, ka: ka)),
            BodyLoadDose(seriesIndex: 1, amount: 20, timestamp: grid[0], kinetics: .immediate(ke: ke, ka: ka)),
        ]
        let out = BodyLevelsManager.sample(doses: doses, dates: grid, seriesCount: 2)
        #expect(out.count == 2)
        // Same kinetics, 5× the dose → series 0 is 5× series 1 at every sample.
        for i in 1 ..< grid.count {
            #expect(abs(out[0][i] - 5 * out[1][i]) < 1e-6)
        }
    }

    /// The sampler leaves a first-order dose out past its tail
    /// (``BodyLevelsManager/tailHalfLives``), and the plan leaves out a dose
    /// whose tail ends before the window. Against the sum of every dose at
    /// every date, each sample differs by under 0.1% of the largest dose, and
    /// the doses past their tail at the window's start add under that again.
    @Test
    func `Leaving out doses past their tail moves no sample by more than 0.1% of a dose`() {
        let hour = 60.0
        let kinetics: [DoseKinetics] = [
            .immediate(ke: PKModel.ke(fromHalfLifeMinutes: 90), ka: PKModel.defaultKa(ke: PKModel.ke(fromHalfLifeMinutes: 90))),
            // Absorption and elimination at nearly one rate leave the most behind.
            .immediate(ke: PKModel.ke(fromHalfLifeMinutes: 240), ka: PKModel.ke(fromHalfLifeMinutes: 240) * 1.01),
            // Absorption slower than elimination (flip-flop).
            .immediate(ke: PKModel.ke(fromHalfLifeMinutes: 60), ka: PKModel.ke(fromHalfLifeMinutes: 600)),
            // Taken over two hours.
            .immediate(
                ke: PKModel.ke(fromHalfLifeMinutes: 300), ka: PKModel.defaultKa(ke: PKModel.ke(fromHalfLifeMinutes: 300)),
                consumptionDurationMinutes: 120,
            ),
        ]
        // Ninety days of doses, a few a day; a fourteen-day window at its end.
        var doses: [BodyLoadDose] = []
        for day in 0 ..< 90 {
            for (index, kinetics) in kinetics.enumerated() where (day + index).isMultiple(of: 2) {
                let timestamp = base.addingTimeInterval((Double(day) * 24 + Double(index) * 3) * hour * 60)
                doses.append(BodyLoadDose(seriesIndex: index, amount: 10 + Double(index * 5), timestamp: timestamp, kinetics: kinetics))
            }
        }
        let largest = doses.map(\.amount).max() ?? 0
        let windowStart = base.addingTimeInterval(76 * 24 * hour * 60)
        let grid = dates(from: windowStart, count: 1_344, stepMinutes: 15)

        // Every dose at every date: the sum the cut stands in for.
        var oracle = Array(repeating: [Double](repeating: 0, count: grid.count), count: kinetics.count)
        for dose in doses {
            for (i, date) in grid.enumerated() where date >= dose.timestamp {
                oracle[dose.seriesIndex][i] += dose.amount * dose.kinetics.fractionInBody(at: date.timeIntervalSince(dose.timestamp) / 60)
            }
        }
        let kept = doses.filter { dose in
            let tailEnd = dose.timestamp.addingTimeInterval(dose.kinetics.tailMinutes(halfLives: BodyLevelsManager.tailHalfLives) * 60)
            return tailEnd >= windowStart
        }
        #expect(kept.count < doses.count / 2)
        let out = BodyLevelsManager.sample(doses: kept, dates: grid, seriesCount: kinetics.count)

        for series in kinetics.indices {
            let drift = zip(out[series], oracle[series]).map { abs($0 - $1) }.max() ?? 0
            #expect(drift < 0.001 * largest * 2, "series \(series)")
            #expect(zip(out[series], oracle[series]).allSatisfy { $0 <= $1 + 1e-9 })
        }
        // A cut that keeps a dose's tail longer than it lasts would leave
        // these equal; one that cuts it short moves a sample past the bound.
        #expect(out != oracle)
    }

    /// What a first-order dose leaves at the end of its tail, for the kinetics
    /// that leave the most: absorption and elimination at one rate.
    @Test
    func `A dose leaves under 0.1% of itself at the end of its tail`() {
        for halfLife in [30.0, 240, 2_880] {
            let ke = PKModel.ke(fromHalfLifeMinutes: halfLife)
            for ka in [ke * 1.01, ke * 2, PKModel.defaultKa(ke: ke), ke / 3] {
                let kinetics = DoseKinetics.immediate(ke: ke, ka: ka)
                let tail = kinetics.tailMinutes(halfLives: BodyLevelsManager.tailHalfLives)
                #expect(kinetics.fractionInBody(at: tail) < 0.001, "t½ \(halfLife), ka \(ka)")
            }
        }
    }
}
