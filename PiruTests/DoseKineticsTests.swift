import Foundation
import Testing
@testable import Piru

/// The multi-input release model every body-load figure of a dose reads. Pure math on
/// hand-fed inputs: the release profiles themselves are data, checked in the pipeline.
@Suite("DoseKinetics")
struct DoseKineticsTests {
    /// Methylphenidate's catalog half-life and an immediate-release absorption that
    /// peaks near 78 minutes, the parent profile a Concerta overcoat absorbs like.
    private let ke = PKModel.ke(fromHalfLifeMinutes: 210)
    private var immediateKa: Double {
        PKModel.estimateKa(timeToPeak: 77.5, ke: ke)
    }

    private func concerta(window: Double = 420) -> DoseKinetics {
        DoseKinetics(ke: ke, inputs: [
            .init(fraction: 0.22, lagMinutes: 0, release: .firstOrder(ka: immediateKa)),
            .init(fraction: 0.78, lagMinutes: 0, release: .zeroOrder(minutes: window)),
        ])
    }

    @Test
    func `One input with no lag is the one-compartment model exactly`() {
        let kinetics = DoseKinetics.immediate(ke: ke, ka: immediateKa)
        for minutes in [0.0, 30, 90, 240, 600] {
            #expect(kinetics.concentration(at: minutes) == PKModel.concentration(at: minutes, ke: ke, ka: immediateKa))
            #expect(kinetics.fractionRemaining(at: minutes) == PKModel.fractionRemainingInBody(at: minutes, ke: ke, ka: immediateKa))
        }
        #expect(kinetics.peakMinutes == PKModel.tmax(ke: ke, ka: immediateKa))
    }

    @Test
    func `Fractions are rescaled to sum to one`() {
        let thirds = DoseKinetics(ke: ke, inputs: (0 ..< 3).map {
            .init(fraction: 0.3333, lagMinutes: Double($0) * 240, release: .firstOrder(ka: immediateKa))
        })
        #expect(abs(thirds.inputs.reduce(0) { $0 + $1.fraction } - 1) < 1e-12)
    }

    @Test
    func `Concerta rises to a peak near the labeled 6.8 hours, far past the tablet's`() {
        let peakHours = concerta().peakMinutes / 60
        #expect(peakHours > 6 && peakHours < 8, "peak at \(peakHours) h")
        #expect(DoseKinetics.immediate(ke: ke, ka: immediateKa).peakMinutes / 60 < 2)
    }

    @Test
    func `A zero-order core is still in the body while it releases`() {
        let kinetics = concerta()
        // Halfway through the window, the core's unreleased half alone is 39% of the dose.
        #expect(kinetics.fractionRemaining(at: 210) > 0.39)
        // Remaining never rises.
        var last = 1.0
        for minutes in stride(from: 0.0, through: 1_440, by: 15) {
            let value = kinetics.fractionRemaining(at: minutes)
            #expect(value <= last + 1e-12)
            last = value
        }
    }

    @Test
    func `Two bead halves four hours apart give two humps`() {
        let ritalinLA = DoseKinetics(ke: ke, inputs: [
            .init(fraction: 0.5, lagMinutes: 0, release: .firstOrder(ka: immediateKa)),
            .init(fraction: 0.5, lagMinutes: 240, release: .firstOrder(ka: immediateKa)),
        ])
        let first = ritalinLA.concentration(at: 80)
        let trough = ritalinLA.concentration(at: 250)
        let second = ritalinLA.concentration(at: 320)
        #expect(first > trough && second > trough)
        #expect(ritalinLA.peakMinutes > 240, "the second hump is the higher one")
    }

    @Test
    func `A lagged input leaves the whole dose in the body until it starts`() {
        let jornay = DoseKinetics(ke: ke, inputs: [
            .init(fraction: 1, lagMinutes: 600, release: .firstOrder(ka: PKModel.estimateKa(timeToPeak: 240, ke: ke))),
        ])
        #expect(jornay.fractionRemaining(at: 599) == 1)
        #expect(jornay.concentration(at: 599) == 0)
        #expect(abs(jornay.peakMinutes - 840) < 5, "peak at \(jornay.peakMinutes) min")
        let cleared = jornay.minutesUntilRemaining(0.03)
        #expect(cleared.map { $0 > 840 } == true)
        #expect(cleared.map { jornay.fractionRemaining(at: $0) <= 0.03 } == true)
    }

    /// Azstarys as ``PKResolver`` builds it: 30% dexmethylphenidate absorbed like a
    /// tablet, 70% serdexmethylphenidate converted in the gut with an 11.7 h
    /// half-life, slower than methylphenidate is cleared (flip-flop).
    private var azstarys: DoseKinetics {
        DoseKinetics(ke: ke, inputs: [
            .init(fraction: 0.3, lagMinutes: 0, release: .firstOrder(ka: immediateKa)),
            .init(fraction: 0.7, lagMinutes: 0, release: .firstOrder(ka: PKModel.ke(fromHalfLifeMinutes: 702))),
        ])
    }

    @Test
    func `Azstarys peaks near the labeled 2 hours and declines at the conversion rate`() {
        let kinetics = azstarys
        let peakHours = kinetics.peakMinutes / 60
        #expect(peakHours > 1.5 && peakHours < 2.5, "peak at \(peakHours) h")
        // The terminal slope is the 11.7 h conversion, not methylphenidate's 3.5 h.
        let apparent = log(2) * 480 / log(kinetics.concentration(at: 960) / kinetics.concentration(at: 1_440)) / 60
        #expect(apparent > 10.5 && apparent < 12.5, "terminal half-life \(apparent) h")
        #expect(kinetics.terminalRate == PKModel.ke(fromHalfLifeMinutes: 702))
    }

    @Test
    func `A lone input slower than elimination peaks late, not at the dose`() {
        let prodrug = DoseKinetics(ke: ke, inputs: [
            .init(fraction: 1, lagMinutes: 0, release: .firstOrder(ka: PKModel.ke(fromHalfLifeMinutes: 702))),
        ])
        // The label's serdexmethylphenidate-alone Tmax is about 8 h.
        let peakHours = prodrug.peakMinutes / 60
        #expect(peakHours > 7.5 && peakHours < 9.5, "peak at \(peakHours) h")
        #expect(prodrug.concentration(at: prodrug.peakMinutes) > prodrug.concentration(at: 60))
    }

    @Test
    func `A flip-flop tail is drawn until the slow input has gone`() {
        let kinetics = azstarys
        let tail = kinetics.tailMinutes(halfLives: 6)
        #expect(kinetics.concentration(at: tail) < kinetics.peakConcentration * 0.03)
        var last = 1.0
        for minutes in stride(from: 0.0, through: 4_320, by: 15) {
            let value = kinetics.fractionRemaining(at: minutes)
            #expect(value <= last + 1e-12)
            last = value
        }
        let cleared = kinetics.minutesUntilRemaining(0.03)
        #expect(cleared.map { kinetics.fractionRemaining(at: $0) <= 0.03 } == true)
    }

    @Test
    func `Inputs faster than elimination keep elimination's tail`() {
        let kinetics = concerta()
        #expect(kinetics.terminalRate == ke)
        #expect(kinetics.tailMinutes(halfLives: 6) == log(2) / ke * 6 + kinetics.releaseEndMinutes)
    }

    @Test
    func `The tail is searched past the last rising input`() {
        let kinetics = concerta()
        let tail = kinetics.minutesUntilConcentration(0.03, maxMinutes: 210 * 8 + kinetics.releaseEndMinutes)
        #expect(tail > kinetics.releaseEndMinutes)
        #expect(kinetics.concentration(at: tail) <= kinetics.peakConcentration * 0.03 + 1e-9)
    }

    // MARK: - The solved peak

    /// The peak of a multi-input release, scanned at the call rather than read
    /// from the dose: a 400-sample scan of the rising span and a ternary refine
    /// around the best sample, on the dose's own ``DoseKinetics/concentration(at:)``.
    /// ``DoseKinetics/peakMinutes`` must answer this to the bit.
    private func scannedPeakMinutes(of kinetics: DoseKinetics) -> Double {
        let end = kinetics.releaseEndMinutes
        guard end > 0 else { return 0 }
        let steps = 400
        let step = end / Double(steps)
        var best = 0.0
        var bestValue = -1.0
        for i in 0 ... steps {
            let t = Double(i) * step
            let value = kinetics.concentration(at: t)
            if value > bestValue { best = t; bestValue = value }
        }
        var lo = max(0, best - step), hi = min(end, best + step)
        for _ in 0 ..< 40 where hi - lo > 0.1 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if kinetics.concentration(at: a) < kinetics.concentration(at: b) { lo = a } else { hi = b }
        }
        return (lo + hi) / 2
    }

    /// The release end, worked out at the call: the latest input's own Tmax or the
    /// close of its release window, plus any consumption span.
    private func computedReleaseEndMinutes(of kinetics: DoseKinetics) -> Double {
        let base = kinetics.inputs.map { input -> Double in
            switch input.release {
            case let .firstOrder(ka): input.lagMinutes + DoseKinetics.firstOrderPeak(ke: kinetics.ke, ka: ka)
            case let .zeroOrder(minutes): input.lagMinutes + minutes
            }
        }.max() ?? 0
        return base + kinetics.consumptionDurationMinutes
    }

    @Test
    func `A multi-input release carries the peak its own scan finds`() {
        let fixtures: [(String, DoseKinetics)] = [
            ("Concerta", concerta()),
            ("Concerta, 10 h core", concerta(window: 600)),
            ("Azstarys", azstarys),
            ("Jornay", DoseKinetics(ke: ke, inputs: [
                .init(fraction: 1, lagMinutes: 600, release: .firstOrder(ka: PKModel.estimateKa(timeToPeak: 240, ke: ke))),
            ])),
            ("Ritalin LA", DoseKinetics(ke: ke, inputs: [
                .init(fraction: 0.5, lagMinutes: 0, release: .firstOrder(ka: immediateKa)),
                .init(fraction: 0.5, lagMinutes: 240, release: .firstOrder(ka: immediateKa)),
            ])),
            ("a tablet sipped over 90 min", DoseKinetics(
                ke: ke,
                inputs: [.init(fraction: 1, lagMinutes: 0, release: .firstOrder(ka: immediateKa))],
                consumptionDurationMinutes: 90,
            )),
        ]
        for (name, kinetics) in fixtures {
            #expect(kinetics.releaseEndMinutes == computedReleaseEndMinutes(of: kinetics), "\(name) release end")
            #expect(kinetics.peakMinutes == scannedPeakMinutes(of: kinetics), "\(name) peak")
            #expect(kinetics.peakConcentration == kinetics.concentration(at: kinetics.peakMinutes), "\(name) peak value")
        }
    }

    @Test
    func `A bolus one-compartment dose keeps the closed-form Tmax`() {
        let kinetics = DoseKinetics.immediate(ke: ke, ka: immediateKa)
        #expect(kinetics.peakMinutes == PKModel.tmax(ke: ke, ka: immediateKa))
        #expect(kinetics.releaseEndMinutes == DoseKinetics.firstOrderPeak(ke: ke, ka: immediateKa))
        #expect(kinetics.peakConcentration == kinetics.concentration(at: kinetics.peakMinutes))
    }

    @Test
    func `A zero-order dose reads its closed-form peak, bolus or sipped`() {
        let alcohol = PKModel.ZeroOrderKinetics(bioavailability: 0.9, vmaxMgPerMin: 130, ka: 0.05)
        let bolus = DoseKinetics.zeroOrder(alcohol, doseMg: 28_000)
        #expect(bolus.peakMinutes == PKModel.ZeroOrderCourse.singleDosePeakMinutes(
            doseMg: 28_000, kinetics: alcohol, consumptionDurationMinutes: 0,
        ))
        #expect(bolus.peakMinutes == PKModel.zeroOrderPeakMinutes(doseMg: 28_000, kinetics: alcohol))
        #expect(bolus.releaseEndMinutes == bolus.peakMinutes)
        #expect(bolus.peakConcentration == bolus.concentration(at: bolus.peakMinutes))

        let sipped = DoseKinetics.zeroOrder(alcohol, doseMg: 42_000, consumptionDurationMinutes: 60)
        #expect(sipped.peakMinutes == PKModel.ZeroOrderCourse.singleDosePeakMinutes(
            doseMg: 42_000, kinetics: alcohol, consumptionDurationMinutes: 60,
        ))
        #expect(sipped.peakMinutes > 60, "the peak sits past the last sip")
        #expect(sipped.releaseEndMinutes == sipped.peakMinutes)
        // The drink's own course, read at the solved peak, is the highest point of the curve.
        let peak = sipped.concentration(at: sipped.peakMinutes)
        #expect(sipped.peakConcentration == peak)
        for minutes in stride(from: 0.0, through: 600, by: 5) {
            #expect(sipped.concentration(at: minutes) <= peak + 1e-12, "higher at \(minutes) min")
        }
    }

    @Test
    func `Equal doses carry equal solved peaks`() {
        let a = concerta()
        let b = concerta()
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
        #expect(a.peakMinutes == b.peakMinutes)
        #expect(concerta(window: 600) != a)
    }
}
