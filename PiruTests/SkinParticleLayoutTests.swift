import CoreGraphics
import Foundation
import Testing
@testable import Piru

@Suite("Skin particle layout")
struct SkinParticleLayoutTests {
    /// A realistic `Date.timeIntervalSinceReferenceDate` (~8.2 × 10^8 s), where
    /// `time mod size` jumps by arbitrary fractions of the screen on a 1 pt resize.
    private static let wallTime: TimeInterval = 820_000_123.456

    @Test
    func `Glyph stickers stay deterministic in normalized coordinates regardless of canvas size`() {
        let first = SceneRenderer.glyphPlacements(glyphCount: 6)
        let second = SceneRenderer.glyphPlacements(glyphCount: 6)
        #expect(first == second)
        #expect(first.count == 32)
        for item in first {
            #expect((0 ... 1).contains(item.u))
            #expect((0 ... 1).contains(item.v))
            #expect((0 ..< 6).contains(item.glyphIndex))
        }

        // Resizing a window by 1 pt shifts each rendered coordinate by at most 1 pt.
        let small = CGSize(width: 390, height: 844)
        let nudged = CGSize(width: 391, height: 845)
        for item in first {
            let x1 = item.u * small.width
            let x2 = item.u * nudged.width
            let top1 = min(80, small.height * 0.1)
            let top2 = min(80, nudged.height * 0.1)
            let y1 = top1 + item.v * (small.height - top1)
            let y2 = top2 + item.v * (nudged.height - top2)
            #expect(abs(x2 - x1) <= 1.001)
            #expect(abs(y2 - y1) <= 1.001)
        }
    }

    @Test
    func `Night-sky stars stay deterministic in normalized coordinates regardless of canvas size`() {
        let a = SceneRenderer.starPlacements(seed: 0x750C_1, density: 1.0)
        let b = SceneRenderer.starPlacements(seed: 0x750C_1, density: 1.0)
        #expect(a == b)
        #expect(a.count == 170)
        for star in a {
            #expect((0 ..< 1).contains(star.u))
            #expect((0 ..< 1).contains(star.v))
        }

        // Changing canvas height by 1 pt shifts every star smoothly by <= 1 pt.
        for star in a {
            #expect(abs(star.v * 845 - star.v * 844) <= 1.001)
            #expect(abs(star.u * 1_280 - star.u * 1_279) <= 1.001)
        }
    }

    @Test
    func `Bubbles and jellyfish rescale smoothly on resize at large wall-clock timestamps`() {
        let bubbles = SceneRenderer.bubblePlacements(time: Self.wallTime)
        #expect(bubbles.count == 26)
        for b in bubbles {
            #expect((0 ..< 1).contains(b.u))
            #expect((0 ..< 1).contains(b.v))
            let y844 = 844 + 30 - b.v * (844 + 60)
            let y845 = 845 + 30 - b.v * (845 + 60)
            #expect(abs(y845 - y844) <= 1.001)
        }

        let jellies = SceneRenderer.jellyfishPlacements(speciesCount: 8, time: Self.wallTime)
        #expect(jellies.count == 7)
        for j in jellies {
            #expect((0.12 ... 0.88).contains(j.u))
            #expect((0 ..< 1).contains(j.v))
            let y844 = 844 + 160 - j.v * (844 + 240)
            let y845 = 845 + 160 - j.v * (845 + 240)
            #expect(abs(y845 - y844) <= 1.001)
        }
    }

    @Test
    func `wrappedUnit stays inside [0, 1) for positive and negative drift rates`() {
        for rate in [-22.0 / 860.0, -3.0 / 600.0, 0.0, 16.0 / 1_080.0, 42.0 / 900.0] {
            let phase = SceneRenderer.wrappedUnit(start: 0.37, rate: rate, time: Self.wallTime)
            #expect(phase >= 0 && phase < 1)
        }
        // Advancing time slightly produces a smooth, small change in phase.
        let p0 = SceneRenderer.wrappedUnit(start: 0.25, rate: 0.05, time: Self.wallTime)
        let p1 = SceneRenderer.wrappedUnit(start: 0.25, rate: 0.05, time: Self.wallTime + 0.1)
        let delta = abs(p1 - p0)
        #expect(min(delta, 1 - delta) < 0.01)
    }
}
