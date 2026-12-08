import Foundation
import Testing
@testable import Piru

@Suite("Kaleidoscope pattern")
nonisolated struct KaleidoscopePatternTests {
    /// Reformer on ely.pink prints a seed's fold under its picture; these are
    /// its readouts.
    @Test
    func `A seed grows the fold Reformer grows from it`() {
        let piru = KaleidoscopePattern(seed: "piru")
        #expect(abs(piru.fold.x - 0.62375) < 1e-9 && abs(piru.fold.y - 0.56375) < 1e-9 && abs(piru.fold.z - 0.59375) < 1e-9)
        #expect(piru.folds == 13)
        #expect(abs(piru.tile - 0.80) < 1e-9)
        let yuna = KaleidoscopePattern(seed: "yuna")
        #expect(abs(yuna.fold.x - 0.45) < 1e-9 && abs(yuna.fold.y - 0.53) < 1e-9 && abs(yuna.fold.z - 0.40) < 1e-9)
        #expect(yuna.folds == 13)
    }

    @Test
    func `Case and spaces do not change a seed, and an empty one still grows`() {
        #expect(KaleidoscopePattern(seed: " Pi Ru ") == KaleidoscopePattern(seed: "piru"))
        #expect(KaleidoscopePattern(seed: "") == KaleidoscopePattern(seed: "yuna"))
        #expect(KaleidoscopePattern(seed: "kiri") != KaleidoscopePattern(seed: "kira"))
    }

    @Test(arguments: ["piru", "a", "0", "ほしみ", "🌙", String(repeating: "z", count: 200)])
    func `Every seed stays inside what the shader draws`(seed: String) {
        let pattern = KaleidoscopePattern(seed: seed)
        #expect(pattern.folds >= 9 && pattern.folds <= 13)
        #expect(pattern.tile >= 0.78 && pattern.tile <= 0.95)
        for value in [pattern.fold.x, pattern.fold.y, pattern.fold.z] {
            #expect(value >= 0.39 && value <= 0.78)
        }
    }

    /// The reason the line is looked for at all: off it, one shape fills the
    /// screen.
    @Test
    func `Along its line the default pattern never floods the screen and is never dark`() {
        let pattern = KaleidoscopePattern(seed: KaleidoscopePattern.defaultSeed)
        let flight = KaleidoscopeFlight.piru
        for station in 0 ..< 12 {
            let z = Float(2 * pattern.tile * Double(station) / 12)
            let share = KaleidoscopeFlight.litShare(pattern: pattern, origin: SIMD3(Float(flight.x), Float(flight.y), z), heading: SIMD2(0.35, 0))
            #expect(share > 0.08 && share < KaleidoscopeFlight.floodShare, "station \(station)")
        }
    }

    /// A coarse search: the full one is a third of a second optimized and
    /// most of a minute in a test build.
    @Test
    func `A sparse fold is turned up until it lights its share`() {
        let pattern = KaleidoscopePattern(seed: "yuna")
        let flight = KaleidoscopeFlight.plan(for: pattern, lines: 2, stations: 4)
        #expect(flight.gain > 1 && flight.gain <= KaleidoscopeFlight.mostGain)
        #expect(flight.x > 0 && flight.x < pattern.tile && flight.y > 0 && flight.y < pattern.tile)
        #expect(flight.start >= 0 && flight.start < 2 * pattern.tile)
    }

    @Test
    func `Reset Pattern keeps the blur, which is a matter of reading`() throws {
        var settings = KaleidoscopeSettings()
        settings.blur = 0.6
        settings.mirrors = 4
        let read = try JSONDecoder().decode(KaleidoscopeSettings.self, from: JSONEncoder().encode(settings))
        #expect(read.blur == 0.6 && read.scene.blur == 0.6)
        let over = try JSONDecoder().decode(KaleidoscopeSettings.self, from: Data(#"{"blur":7}"#.utf8))
        #expect(over.blur == 1)
    }

    @Test
    func `A flight planned for another arithmetic is looked for again, and the rest of the settings is kept`() throws {
        let stale = Data(#"{"seed":"moth","mirrors":4,"flight":{"x":0.1,"y":0.2,"start":0.3,"gain":5}}"#.utf8)
        let read = try JSONDecoder().decode(KaleidoscopeSettings.self, from: stale)
        #expect(read.flight == nil && read.seed == "moth" && read.mirrors == 4)

        var kept = KaleidoscopeSettings()
        kept.seed = "moth"
        kept.flight = KaleidoscopeFlight(x: 0.1, y: 0.2, start: 0.3)
        let again = try JSONDecoder().decode(KaleidoscopeSettings.self, from: JSONEncoder().encode(kept))
        #expect(again.flight == kept.flight)
    }

    @Test
    func `A change of speed carries the scene's clock on from where it was`() {
        var settings = KaleidoscopeSettings()
        #expect(settings.clock(at: 1000) == 1000)
        let before = settings.clock(at: 5000)
        settings.clockValue = before
        settings.clockSetAt = 5000
        settings.speed = 2
        #expect(settings.clock(at: 5000) == before)
        #expect(settings.clock(at: 5010) == before + 20)
    }

    @Test
    func `Settings stored by an older build read as themselves plus the defaults`() throws {
        let old = try JSONDecoder().decode(KaleidoscopeSettings.self, from: Data(#"{"fixedHue":200}"#.utf8))
        #expect(old.fixedHue == 200)
        #expect(old.seed == KaleidoscopePattern.defaultSeed && old.mirrors == 6 && old.speed == 1 && old.melt == 0)
        let wild = try JSONDecoder().decode(KaleidoscopeSettings.self, from: Data(#"{"mirrors":5,"speed":90,"zoom":-3,"melt":7}"#.utf8))
        #expect(wild.mirrors == 6 && wild.speed == 2 && wild.zoom == 0 && wild.melt == 1)
    }

    @Test
    func `Zoom runs from Reformer's widest view to its closest`() {
        var settings = KaleidoscopeSettings()
        #expect(abs(settings.scene.view - 1.05) < 1e-9)
        settings.zoom = 0
        #expect(abs(settings.scene.view - 1.6) < 1e-9)
        settings.zoom = 1
        #expect(abs(settings.scene.view - 0.5) < 1e-9)
    }

    @Test
    func `A seed grows the hall Reformer grows from it`() {
        let piru = KaleidoscopePattern(seed: "piru")
        #expect(piru.hallCut == 3.2)
        #expect(piru.hallTurns == SIMD2(0.2618, 0))
        #expect(piru.hallRoll == 0.012)
    }

    @Test
    func `An engine this build does not know reads as the one the skin comes with`() throws {
        let later = try JSONDecoder().decode(KaleidoscopeSettings.self, from: Data(#"{"engine":"forms","detail":4,"line":-1}"#.utf8))
        #expect(later.engine == .fractal && later.detail == 1 && later.line == 0)
        let halls = try JSONDecoder().decode(KaleidoscopeSettings.self, from: Data(#"{"engine":"halls"}"#.utf8))
        #expect(halls.engine == .halls)
        #expect(halls.scene.cuts == 4 && abs(halls.scene.lineWidth - 1.05) < 1e-9)
    }

    @Test(arguments: [0.0, 59.5, 86400, 817_000_000, 817_012_345.678])
    func `The halls' eye stays small enough for the shader, whatever the clock`(time: Double) {
        let motion = KaleidoscopeMotion(time: time, wallTime: time, scene: .resting)
        #expect(abs(motion.hallEye.x) <= 0.05 && abs(motion.hallEye.y) <= 0.05)
        #expect(motion.hallEye.z >= 0 && motion.hallEye.z <= Float(KaleidoscopeMotion.hallStretch))
        #expect(abs(motion.hallLook.x) <= 0.22 && abs(motion.hallLook.y) <= 0.16)
        #expect(abs(motion.hallRoll) <= 2 * .pi)
    }
}
