import Foundation
import Testing
@testable import Piru

@Suite("Shared zero-order chart scaling")
struct ZeroOrderDisplayCurveTests {
    private let start = Date(timeIntervalSince1970: 0)
    private let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 0.9, vmaxMgPerMin: 95, ka: 0.026)

    private func date(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func curve(_ doses: [(Double, Double, Double)]) -> ZeroOrderDisplayCurve {
        let course = PKModel.ZeroOrderCourse(
            doses: doses.map { .init(timestamp: date($0.0), amountMg: $0.1) }, kinetics: kinetics,
        )
        return ZeroOrderDisplayCurve(course: course, weights: doses.map(\.2))
    }

    @Test
    func `A cleared occasion cannot change the current curve height`() {
        let current = curve([(0, 14_000, 0.35)])
        let history = curve([(-10_080, 140_000, 1), (0, 14_000, 0.35)])
        for minutes in stride(from: 0.0, through: 180, by: 10) {
            #expect(abs(history.value(at: date(minutes)) - current.value(at: date(minutes))) < 1e-12)
        }
    }

    @Test
    func `A future occasion cannot change an earlier curve height`() {
        let current = curve([(0, 14_000, 0.35)])
        let future = curve([(0, 14_000, 0.35), (10_080, 140_000, 1)])
        for minutes in stride(from: 0.0, through: 180, by: 10) {
            #expect(future.value(at: date(minutes)) == current.value(at: date(minutes)))
        }
    }

    @Test
    func `Splitting a heavy drink does not change its height or shared tail`() {
        let split = curve(Array(repeating: (0, 14_000, 0.35), count: 4))
        let combined = curve([(0, 56_000, 1.4)])
        for minutes in stride(from: 0.0, through: 600, by: 10) {
            #expect(abs(split.value(at: date(minutes)) - combined.value(at: date(minutes))) < 1e-12)
        }
        #expect(split.value(at: date(240)) > 0)
    }

    @Test
    func `Small sips retain a linear magnitude when pooled`() {
        let split = curve(Array(repeating: (0, 1_000, 0.025), count: 6))
        let combined = curve([(0, 6_000, 0.15)])
        #expect(combined.value(at: date(15)) > 0)
        #expect(abs(split.value(at: date(15)) - combined.value(at: date(15))) < 1e-12)
    }

    @Test
    func `A new occasion uses its own scale while retaining residual absorption`() {
        let display = curve([(0, 14_000, 0.35), (180, 14_000, 1)])
        let content = display.course.content(at: date(210)).circulatingMg
        #expect(content > 0)
        #expect(abs(display.value(at: date(210)) - content / 14_000) < 1e-12)
    }

    @Test
    func `Empty or mismatched chart inputs do not invent a curve`() {
        #expect(curve([]).value(at: start) == 0)
        let course = PKModel.ZeroOrderCourse(doses: [.init(timestamp: start, amountMg: 14_000)], kinetics: kinetics)
        #expect(ZeroOrderDisplayCurve(course: course, weights: []).value(at: date(30)) == 0)
        #expect(curve([(0, 14_000, 0.35)]).value(at: date(-1)) == 0)
    }
}
