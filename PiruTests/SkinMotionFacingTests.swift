import Testing
@testable import Piru

/// The turn of the screen against the device the accelerometer is fixed in
/// (`SkinMotion.Facing`).
@Suite("Skin motion facing")
struct SkinMotionFacingTests {
    /// Gravity in the device's own frame when the screen is held upright in
    /// each turn: toward the device's bottom in portrait, and toward
    /// whichever of its sides is lowest when it is turned.
    private static let gravityHeldUpright: [(SkinMotion.Facing, x: Double, y: Double)] = [
        (.portrait, 0, -1),
        (.upsideDown, 0, 1),
        // The device's bottom is at the screen's left: its right side is down.
        (.bottomLeft, 1, 0),
        // The device's bottom is at the screen's right: its left side is down.
        (.bottomRight, -1, 0),
    ]

    @Test
    func `Held upright, gravity points down the screen however the screen is turned`() {
        for (facing, x, y) in Self.gravityHeldUpright {
            let onScreen = facing.onScreen(x: x, y: y)
            #expect(abs(onScreen.x) < 1e-12, "\(facing)")
            #expect(abs(onScreen.y + 1) < 1e-12, "\(facing)")
        }
    }

    @Test
    func `A lean to the screen's right reads as right in every turn`() {
        // Leaning the top of the screen to the right swings gravity toward
        // the screen's right: a quarter turn clockwise of straight down.
        for (facing, x, y) in Self.gravityHeldUpright {
            let leaned = facing.onScreen(x: x * 0.9 + -y * 0.3, y: y * 0.9 + x * 0.3)
            let rest = facing.onScreen(x: x, y: y)
            #expect(leaned.x - rest.x > 0.25, "\(facing)")
        }
    }

    @Test
    func `A turn keeps lengths and handedness`() {
        for facing in [SkinMotion.Facing.portrait, .upsideDown, .bottomLeft, .bottomRight] {
            let a = facing.onScreen(x: 1, y: 0), b = facing.onScreen(x: 0, y: 1)
            #expect(abs(a.x * a.x + a.y * a.y - 1) < 1e-12)
            #expect(abs(a.x * b.x + a.y * b.y) < 1e-12)
            // Right-handed still: x to y is a quarter turn counterclockwise.
            #expect(abs(a.x * b.y - a.y * b.x - 1) < 1e-12)
        }
    }
}
