import CoreGraphics
import Foundation
import Testing
@testable import Piru

@Suite("Kaleidoscope motion")
@MainActor
struct KaleidoscopeMotionTests {
    /// The backdrop's clock today: seconds since 2001.
    private nonisolated static let now: Double = 817_000_000

    @Test
    func `Time zero is the view Reduce Motion holds`() {
        let held = KaleidoscopeMotion(time: 0, wallTime: 0, scene: .resting)
        #expect(held.rotation == 0)
        #expect(abs(Double(held.origin.z) - KaleidoscopeFlight.piru.start) < 1e-6)
        #expect(abs(held.orbit.x - 0.35) < 1e-6)
        #expect(held.orbit.y == 0)
        let fold = KaleidoscopePattern(seed: KaleidoscopePattern.defaultSeed).fold
        #expect(abs(held.fold.x - Float(fold.x)) < 1e-6)
        #expect(abs(held.fold.y - Float(fold.y)) < 1e-6)
        #expect(abs(held.fold.z - Float(fold.z)) < 1e-6)
        #expect(abs(held.zoom - 1.05) < 1e-6)
        #expect(held.center == SIMD2<Float>(0.5, 0.5))
        // Violet, running on to pink.
        #expect(abs(held.hue - KaleidoscopeMotion.hueRest) < 1e-9)
    }

    @Test(arguments: [0, 1, 59.5, 86400, now, now + 0.5, now + 12345.678])
    func `Every value handed to the shader is small`(time: Double) {
        let motion = KaleidoscopeMotion(time: time, wallTime: time, scene: .resting)
        let cell = Float(2 * KaleidoscopeScene.resting.pattern.tile)
        #expect(motion.rotation >= 0 && motion.rotation < 2 * .pi)
        // On its line, whatever the clock.
        #expect(motion.origin.x == Float(KaleidoscopeFlight.piru.x))
        #expect(motion.origin.y == Float(KaleidoscopeFlight.piru.y))
        #expect(motion.origin.z >= 0 && motion.origin.z <= cell)
        #expect(abs(motion.orbit.x) < 0.7 && abs(motion.orbit.y) < 0.3)
        // The fold only makes filaments in a narrow band of its constant.
        #expect(motion.fold.x > 0.48 && motion.fold.x < 0.68)
        #expect(motion.fold.y > 0.48 && motion.fold.y < 0.68)
        #expect(motion.fold.z > 0.48 && motion.fold.z < 0.68)
        #expect(motion.zoom > 0.9 && motion.zoom < 1.2)
        #expect(motion.hue >= 0 && motion.hue < 360)
    }

    /// The reason the clock is reduced in `Double`: at 8e8 seconds a `Float`
    /// steps a minute at a time, so one frame would move nothing and the next
    /// would jump.
    @Test
    func `One frame at today's clock moves the eye by one frame's worth`() {
        let frame = 1.0 / 30
        // Mid-cell, so the step does not cross the wrap.
        let base = (Self.now / KaleidoscopeMotion.flightPeriod).rounded(.down) * KaleidoscopeMotion.flightPeriod + 10
        let a = KaleidoscopeMotion(time: base, wallTime: base, scene: .resting)
        let b = KaleidoscopeMotion(time: base + frame, wallTime: base + frame, scene: .resting)
        let expected = Float(2 * KaleidoscopeScene.resting.pattern.tile * frame / KaleidoscopeMotion.flightPeriod)
        let step = b.origin.z - a.origin.z
        #expect(step > 0)
        #expect(abs(step - expected) < expected * 0.05)
    }

    @Test
    func `Each motion comes back after its own period`() {
        let start = KaleidoscopeMotion(time: 1000, wallTime: 1000, scene: .resting)
        let flown = KaleidoscopeMotion(time: 1000 + KaleidoscopeMotion.flightPeriod, wallTime: 1000 + KaleidoscopeMotion.flightPeriod, scene: .resting)
        #expect(abs(flown.origin.z - start.origin.z) < 1e-4)
        let swayed = KaleidoscopeMotion(time: 1000 + KaleidoscopeMotion.foldPeriods.x, wallTime: 1000 + KaleidoscopeMotion.foldPeriods.x, scene: .resting)
        #expect(abs(swayed.fold.x - start.fold.x) < 1e-5)
        let turned = KaleidoscopeMotion(time: 1000 + KaleidoscopeMotion.turnPeriod, wallTime: 1000 + KaleidoscopeMotion.turnPeriod, scene: .resting)
        #expect(abs(turned.rotation - start.rotation) < 1e-4)
        let colored = KaleidoscopeMotion(time: 1000 + KaleidoscopeMotion.hueRound, wallTime: 1000 + KaleidoscopeMotion.hueRound, scene: .resting)
        #expect(abs(colored.hue - start.hue) < 1e-6)
    }

    @Test
    func `The travelling colors never show green, and never jump`() {
        let green = 120.0 ... 170.0
        var last = KaleidoscopeMotion.hue(at: 0)
        #expect(abs(last - KaleidoscopeMotion.hueRest) < 1e-9)
        for second in stride(from: 0.0, through: KaleidoscopeMotion.hueRound, by: 1) {
            let hue = KaleidoscopeMotion.hue(at: second)
            // The picture's arc, the two grounds and the accent, each ahead of the hue.
            for ahead in [0, 25, KaleidoscopeLight.span, 65, KaleidoscopePalette.accentTurn] {
                #expect(!green.contains((hue + ahead).truncatingRemainder(dividingBy: 360)), "hue \(hue) shows green \(ahead) ahead")
            }
            let step = abs(hue - last)
            #expect(min(step, 360 - step) < 1)
            last = hue
        }
    }

    @Test
    func `The colors go round the wheel too slowly to see move`() {
        // On the way out, clear of both turns.
        let a = KaleidoscopeMotion(time: 100, wallTime: 100, scene: .resting)
        let b = KaleidoscopeMotion(time: 160, wallTime: 160, scene: .resting)
        // A minute moves the arc by a fifth of its own width.
        #expect(abs((b.hue - a.hue) - 360 * 60 / KaleidoscopeMotion.huePeriod) < 1e-6)
        #expect(b.hue - a.hue < KaleidoscopeLight.span / 4)
    }

    @Test(arguments: [true, false])
    func `Every hue's light is a color the display can show`(dark: Bool) {
        for hue in stride(from: 0.0, to: 360, by: 5) {
            let light = KaleidoscopeLight.color(hue: hue, dark: dark)
            #expect(light.isInDisplayP3)
            #expect(light.c > 0.06)
        }
    }

    /// A saturated yellow dims to olive on a dark ground.
    @Test(arguments: [true, false])
    func `Yellow is drawn paler than the rest of the wheel`(dark: Bool) {
        let yellow = KaleidoscopeLight.color(hue: 95, dark: dark)
        for hue in [20.0, 180, 260, 320] {
            #expect(yellow.c < KaleidoscopeLight.color(hue: hue, dark: dark).c)
        }
    }

    @Test(arguments: [true, false])
    func `Yellow is the lightest light and violet the darkest`(dark: Bool) {
        let yellow = KaleidoscopeLight.color(hue: 100, dark: dark)
        let violet = KaleidoscopeLight.color(hue: 280, dark: dark)
        for hue in stride(from: 0.0, to: 360, by: 10) {
            let light = KaleidoscopeLight.color(hue: hue, dark: dark)
            #expect(light.l <= yellow.l + 1e-9)
            #expect(light.l >= violet.l - 1e-9)
        }
    }

    @Test
    func `The arc on show is four neighbors, never opposites`() {
        let arc = KaleidoscopeLight.arc(from: 280, dark: true)
        #expect(arc.count == 4)
        #expect(abs(arc[0].h - 280) < 1e-9)
        #expect(abs(arc[3].h - 340) < 1e-9)
        #expect(KaleidoscopeLight.span <= 90)
    }

    @Test(arguments: [1.0, 2.0, 3.0])
    func `One shaded pixel to a point on every display`(displayScale: CGFloat) {
        #expect(KaleidoscopeField.coarseness(displayScale: displayScale) == displayScale)
    }

    @Test
    func `Drawn whole the scene runs at half the others' frames, and it does not hold the tilt sensor`() {
        #expect(SkinScene.kaleidoscope.frameRate == 15)
        #expect(KaleidoscopeScene.wholeRate == SkinScene.kaleidoscope.frameRate)
        #expect(!SkinScene.kaleidoscope.followsTilt)
        var settings = KaleidoscopeSettings()
        settings.mirrors = 0
        #expect(settings.scene.frameRate == 15)
        settings.mirrors = 1
        #expect(settings.scene.frameRate == 15)
    }

    @Test(arguments: [4, 6])
    func `Under a ring of mirrors, drawn from one wedge, it runs faster and still under the others`(mirrors: Int) {
        var settings = KaleidoscopeSettings()
        settings.mirrors = mirrors
        #expect(settings.scene.frameRate == 24)
        #expect(settings.scene.frameRate < 30)
    }
}
