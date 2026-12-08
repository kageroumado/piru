import SwiftUI
import Testing
@testable import Piru

/// The Aurora skin's night and its lake (`AuroraScene.swift`).
@Suite("Aurora's night")
struct AuroraNightTests {
    @Test
    func `It is never dark and never more than fully active, and each cycle starts where the last ended`() {
        for step in 0 ..< 4_200 {
            let activity = AuroraNight.activity(at: Double(step) * 0.5 - 300)
            #expect(activity >= AuroraNight.quiet - 1e-9 && activity <= 1 + 1e-9)
        }
        #expect(abs(AuroraNight.activity(at: 0) - AuroraNight.quiet) < 1e-9)
        #expect(abs(AuroraNight.activity(at: AuroraNight.cycle - 0.001) - AuroraNight.quiet) < 1e-3)
        #expect(abs(AuroraNight.activity(at: 31) - AuroraNight.activity(at: 31 + AuroraNight.cycle * 12)) < 1e-9)
    }

    @Test
    func `A substorm: a long slow brightening, a breakup that comes at once, a hold, a slow recovery`() {
        let cycle = AuroraNight.cycle
        let breakup = cycle * AuroraNight.growth
        // The brightening is slow: by the breakup it has only got to `brewed`.
        var last = AuroraNight.quiet
        for second in stride(from: 0.0, to: breakup, by: 1) {
            let now = AuroraNight.activity(at: second)
            #expect(now >= last - 1e-9 && now <= AuroraNight.brewed + 1e-9)
            last = now
        }
        // The breakup takes it the rest of the way in a few seconds.
        let over = cycle * (AuroraNight.growth + AuroraNight.breakup)
        #expect(over - breakup < 20)
        #expect(AuroraNight.activity(at: over) == 1)
        #expect(AuroraNight.activity(at: over + cycle * AuroraNight.hold - 1) == 1)
        // And it takes far longer to die away than it took to break.
        last = 1
        for second in stride(from: over + cycle * AuroraNight.hold, to: cycle, by: 1) {
            let now = AuroraNight.activity(at: second)
            #expect(now <= last + 1e-9)
            last = now
        }
        #expect(AuroraNight.recovery > AuroraNight.breakup * 5)
    }

    @Test
    func `The range stands out of the water everywhere, with one great peak right of the middle`() {
        var summit = (u: 0.0, top: 1.0)
        for step in 0 ... 200 {
            let u = Double(step) / 200
            let top = AuroraLand.peaks(u)
            #expect(top < AuroraLand.water)
            if top < summit.top { summit = (u, top) }
        }
        #expect(summit.u > 0.55 && summit.u < 0.8)
        #expect(summit.top > 0.36 && summit.top < 0.46)
    }

    @Test
    func `Snow lies only on high ground, and never above the ridge it lies on`() {
        var capped = 0
        for step in 0 ... 400 {
            let u = Double(step) / 400
            let top = AuroraLand.peaks(u), line = AuroraLand.snow(u)
            #expect(line >= top - 1e-9)
            if top >= 0.50 { #expect(line == top) }
            if line > top + 0.002 { capped += 1 }
        }
        #expect(capped > 40)
    }

    @Test
    func `The hills meet the water in the middle, and the near bank lies below the whole lake's far shore`() {
        #expect(abs(AuroraLand.shoulders(0.5) - AuroraLand.water) < 0.01)
        #expect(AuroraLand.shoulders(0) < AuroraLand.water - 0.05)
        #expect(AuroraLand.shoulders(1) < AuroraLand.water - 0.03)
        for step in 0 ... 20 {
            #expect(AuroraLand.bank(Double(step) / 20) > AuroraLand.water + 0.2)
        }
    }

    @Test
    func `A spruce stands on its base and inside its own height`() {
        var path = Path()
        AuroraLand.spruce(base: CGPoint(x: 100, y: 400), height: 120, seed: 9, into: &path)
        let box = path.boundingRect
        #expect(box.maxY <= 400 + 6 && box.minY >= 400 - 126)
        #expect(box.width > 20 && box.width < 70)
        #expect(abs(box.midX - 100) < 8)
    }
}
