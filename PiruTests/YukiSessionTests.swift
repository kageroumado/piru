import CoreGraphics
import SwiftUI
import Testing
@testable import Piru

/// The Yuki skin's scene keeps Yuki's Pomodoro on the wall clock (`YukiScene.swift`).
@Suite("Yuki's session")
struct YukiSessionTests {
    @Test
    func `It snows for twenty-five minutes and is clear for five`() {
        #expect(YukiSession.focus == 1_500 && YukiSession.rest == 300)
        for minute in stride(from: 2.0, to: 23, by: 1) {
            let session = YukiSession(into: minute * 60)
            #expect(!session.resting)
            #expect(session.snowfall > 0.99)
            #expect(session.clearing == 0)
        }
        for second in stride(from: YukiSession.focus, to: YukiSession.length, by: 10) {
            let session = YukiSession(into: second)
            #expect(session.resting)
            #expect(session.snowfall == 0)
        }
        #expect(YukiSession(into: 27.5 * 60).clearing > 0.99)
    }

    @Test
    func `Snow comes on and thins out rather than switching, and the sky opens and closes the same way`() {
        #expect(YukiSession(into: 0).snowfall == 0)
        #expect(YukiSession(into: 45).snowfall > 0 && YukiSession(into: 45).snowfall < 1)
        #expect(YukiSession(into: YukiSession.focus - 30).snowfall < 0.3)
        #expect(YukiSession(into: YukiSession.focus + 1).clearing < 0.05)
        #expect(YukiSession(into: YukiSession.length - 1).clearing < 0.05)
    }

    @Test
    func `What settles builds through the work and is gone by the next session`() {
        var last = -1.0
        for second in stride(from: 0.0, through: YukiSession.focus - 1, by: 30) {
            let settled = YukiSession(into: second).settled
            #expect(settled >= last)
            last = settled
        }
        #expect(last > 0.99)
        // The rest starts from all of it.
        last = 1
        for second in stride(from: YukiSession.focus, to: YukiSession.length, by: 30) {
            let settled = YukiSession(into: second).settled
            #expect(settled <= last)
            last = settled
        }
        #expect(YukiSession(into: YukiSession.length - 0.5).settled < 0.01)
        #expect(YukiSession(into: 0).settled == 0)
    }

    @Test
    func `The half hour wraps, backward too`() {
        #expect(YukiSession(into: YukiSession.length + 90).into == 90)
        #expect(YukiSession(into: -60).into == YukiSession.length - 60)
    }

    @Test
    func `The clock gives the same half hour at :00 and :30, with the seconds from the renderer's time`() {
        // Minute 13:42 of the day, 17 s into it.
        let clock = SceneClock(date: Calendar.current.date(bySettingHour: 13, minute: 42, second: 0, of: .now) ?? .now)
        let session = YukiSession(clock: clock, time: 60 * 1_000_000 + 17)
        #expect(abs(session.into - (12 * 60 + 17)) < 1e-6)
        let later = SceneClock(date: Calendar.current.date(bySettingHour: 14, minute: 12, second: 0, of: .now) ?? .now)
        #expect(abs(YukiSession(clock: later, time: 17).into - session.into) < 1e-6)
        // Reduce Motion hands the renderer a time of zero: the minute still places it.
        #expect(YukiSession(clock: clock, time: 0).into == 12 * 60)
    }

    @Test
    func `A breath is four seconds in, two held, four out`() {
        #expect(YukiSession.breath(at: 0) == 0)
        #expect(abs(YukiSession.breath(at: 2) - 0.5) < 1e-9)
        #expect(YukiSession.breath(at: 4) == 1)
        #expect(YukiSession.breath(at: 5.9) == 1)
        #expect(abs(YukiSession.breath(at: 8) - 0.5) < 1e-9)
        #expect(YukiSession.breath(at: 10) == 0)
        #expect(YukiSession.breath(at: 12) == YukiSession.breath(at: 2))
    }

    @Test
    func `A crystal is the same crystal every frame, and no two seeds grow the same one`() {
        let centre = CGPoint(x: 100, y: 100)
        let one = SceneRenderer.snowCrystal(at: centre, radius: 12, turn: 0.4, seed: 7)
        #expect(one.description == SceneRenderer.snowCrystal(at: centre, radius: 12, turn: 0.4, seed: 7).description)
        let shapes = Set((0 ..< 30).map { SceneRenderer.snowCrystal(at: centre, radius: 12, turn: 0, seed: UInt64($0)).description })
        #expect(shapes.count > 25)
        // Six arms alike: it fits the circle it was grown in, on every side.
        let box = one.boundingRect
        #expect(box.width <= 24.5 && box.height <= 24.5)
        #expect(box.width > 18 && box.height > 18)
    }

    @Test
    func `Frost only ever adds to what has grown`() {
        var short = Path(), long = Path()
        SceneRenderer.frostFern(from: .zero, heading: 0.8, length: 200, grown: 0.4, seed: 3, into: &short)
        SceneRenderer.frostFern(from: .zero, heading: 0.8, length: 200, grown: 1, seed: 3, into: &long)
        #expect(!short.isEmpty)
        #expect(long.boundingRect.width > short.boundingRect.width)
        // The stem's first joint is the same line in both.
        #expect(long.description.hasPrefix(String(short.description.prefix(40))))
        var none = Path()
        SceneRenderer.frostFern(from: .zero, heading: 0.8, length: 200, grown: 0, seed: 3, into: &none)
        #expect(none.isEmpty)
    }
}
