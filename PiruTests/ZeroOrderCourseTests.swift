import Foundation
import Testing
@testable import Piru

@Suite("Shared zero-order clearance")
struct ZeroOrderCourseTests {
    private let start = Date(timeIntervalSince1970: 0)
    private let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 1, vmaxMgPerMin: 95, ka: 0.026)

    private func date(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func course(_ doses: [(Double, Double)]) -> PKModel.ZeroOrderCourse {
        PKModel.ZeroOrderCourse(
            doses: doses.map { PKModel.ZeroOrderCourse.Dose(timestamp: date($0.0), amountMg: $0.1) },
            kinetics: kinetics,
        )
    }

    @Test
    func `Simultaneous drinks clear like one combined dose`() throws {
        let split = course([(0, 14_000), (0, 14_000)])
        let combined = course([(0, 28_000)])
        for minutes in stride(from: 0.0, through: 400, by: 10) {
            #expect(split.content(at: date(minutes)) == combined.content(at: date(minutes)))
        }
        // Both individual drinks would have cleared by four hours. Together
        // they still contain over 5 g because clearance runs only once.
        #expect(PKModel.zeroOrderBodyContent(doseMg: 14_000, at: 240, kinetics: kinetics) == 0)
        #expect(split.content(at: date(240)).circulatingMg > 5_000)
        let clear = try #require(split.circulationEnd)
        #expect(clear > date(290) && clear < date(300))
    }

    @Test
    func `Staggered drinks share the same elimination budget`() {
        let pooled = course([(0, 14_000), (60, 14_000)])
        let expected = 14_000 * (1 - exp(-0.026 * 240))
            + 14_000 * (1 - exp(-0.026 * 180)) - 95 * 240
        #expect(abs(pooled.content(at: date(240)).circulatingMg - expected) < 1e-8)
        #expect(pooled.content(at: date(240)).circulatingMg > 4_000)
    }

    @Test
    func `Idle clearance cannot be banked for a later drink`() {
        let separated = course([(0, 14_000), (600, 14_000)])
        let fresh = course([(600, 14_000)])
        #expect(abs(separated.content(at: date(660)).circulatingMg - fresh.content(at: date(660)).circulatingMg) < 0.01)
        #expect(separated.content(at: date(660)).circulatingMg > 5_000)
    }

    @Test
    func `Future drinks and input order do not change the current level`() {
        let withFuture = course([(600, 28_000), (60, 14_000), (0, 14_000)])
        let current = course([(0, 14_000), (60, 14_000)])
        #expect(withFuture.content(at: date(120)) == current.content(at: date(120)))
        #expect(withFuture.content(at: date(-1)).remainingMg == 0)
    }

    @Test
    func `Unabsorbed alcohol counts as remaining but never as BAC`() throws {
        let pooled = course([(0, 14_000)])
        #expect(pooled.content(at: start).remainingMg == 14_000)
        #expect(pooled.content(at: start).circulatingMg == 0)
        #expect(try #require(pooled.bloodAlcoholGramsPerDeciliter(at: start, weightKg: 60, vdLitersPerKg: 0.7)) == 0)
        #expect(pooled.content(at: date(30)).circulatingMg > 0)
    }

    @Test
    func `A dose adds mass at its timestamp without an instantaneous BAC jump`() {
        let pooled = course([(0, 28_000), (60, 14_000), (60, 14_000)])
        let before = pooled.content(at: date(60), includingDosesAtDate: false)
        let after = pooled.content(at: date(60))
        #expect(after.circulatingMg == before.circulatingMg)
        #expect(abs(after.remainingMg - before.remainingMg - 28_000) < 1e-8)
    }

    @Test
    func `After absorption the whole pool loses one Vmax per minute`() {
        let pooled = course([(0, 84_000)])
        let drop = pooled.content(at: date(400)).circulatingMg - pooled.content(at: date(460)).circulatingMg
        #expect(abs(drop - 95 * 60) < 3)
    }

    @Test
    func `Remaining threshold is on the pooled descending tail`() throws {
        let pooled = course([(0, 14_000), (60, 14_000)])
        let threshold = 0.03 * 28_000
        let clear = try #require(pooled.dateUntilRemaining(threshold))
        #expect(clear > date(280))
        #expect(pooled.content(at: clear).remainingMg <= threshold)
        #expect(pooled.content(at: clear.addingTimeInterval(-60)).remainingMg > threshold)
    }

    @Test
    func `A threshold crossing after separated occasions never predates the last drink`() throws {
        let pooled = course([(0, 28_000), (300, 14_000)])
        let clear = try #require(pooled.dateUntilRemaining(0.02 * 42_000))
        #expect(clear > date(400))
        #expect(pooled.content(at: clear).remainingMg <= 0.02 * 42_000)
    }

    @Test
    func `BAC converts circulating mg into g per deciliter using body weight`() throws {
        let pooled = course([(0, 40_000)])
        let mg = pooled.content(at: date(100)).circulatingMg
        let bac = try #require(pooled.bloodAlcoholGramsPerDeciliter(at: date(100), weightKg: 60, vdLitersPerKg: 0.7))
        #expect(abs(bac - mg / (0.7 * 60) / 10_000) < 1e-12)
        #expect(bac > 0.06 && bac < 0.07)
        let heavier = try #require(pooled.bloodAlcoholGramsPerDeciliter(at: date(100), weightKg: 120, vdLitersPerKg: 0.7))
        #expect(abs(heavier * 2 - bac) < 1e-12)
    }

    @Test
    func `Bioavailability applies once and total body content cannot exceed input`() {
        let k = PKModel.ZeroOrderKinetics(bioavailability: 0.8, vmaxMgPerMin: 95, ka: 0.026)
        let pooled = PKModel.ZeroOrderCourse(doses: [.init(timestamp: start, amountMg: 14_000)], kinetics: k)
        #expect(pooled.content(at: start).remainingMg == 11_200)
        for minutes in stride(from: 0.0, through: 600, by: 5) {
            let content = pooled.content(at: date(minutes))
            #expect(content.circulatingMg >= 0 && content.unabsorbedMg >= 0)
            #expect(content.remainingMg <= 11_200)
        }
    }

    @Test
    func `Missing or invalid inputs produce no invented BAC`() {
        let empty = course([])
        #expect(empty.content(at: start).remainingMg == 0)
        #expect(empty.end == nil)
        #expect(empty.dateUntilRemaining(1) == nil)
        for weight in [0, -1, Double.nan, Double.infinity] {
            #expect(empty.bloodAlcoholGramsPerDeciliter(at: start, weightKg: weight, vdLitersPerKg: 0.7) == nil)
        }
        #expect(empty.bloodAlcoholGramsPerDeciliter(at: start, weightKg: 60, vdLitersPerKg: 0) == nil)
    }
}
