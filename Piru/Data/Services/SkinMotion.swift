#if os(iOS)
    import CoreMotion
#endif
import Observation
import SwiftUI

/// Device tilt for the decoration layer's parallax — the window into the
/// aquarium. Reports how far the phone is tilted from where it is *usually
/// held*: gravity is low-pass filtered into a resting reference so holding
/// the phone at any angle is neutral and only a change moves the scene.
/// Runs only while a decorated skin is showing with decorations on and
/// Reduce Motion off; otherwise the tilt is zero and no updates are requested.
@Observable
@MainActor
final class SkinMotion {
    static let shared = SkinMotion()

    /// -1 … 1 on each axis, 0 at rest. **Not observed**: it changes 30 times
    /// a second, and a view that tracked it would re-render every live
    /// backdrop on every tick on top of its own clock — which is exactly what
    /// hung the phone. The backdrop reads it inside its timeline closure, so
    /// each frame just picks up the latest value.
    @ObservationIgnored private(set) var tilt: CGPoint = .zero

    /// How the screen is turned against the device the accelerometer is fixed
    /// in. The accelerometer reports in the device's own frame, x to the right
    /// and y to the top of the phone held upright; the scene slides in the
    /// screen's. They are the same frame only in portrait. On a screen turned
    /// on its side (an iPad, an iPhone Duo's inner screen, which opens to
    /// landscape) a tilt to the left arrives on the device's y, and read
    /// unturned it lifts the scene a few points instead of sliding it.
    nonisolated enum Facing: Sendable {
        case portrait
        case upsideDown
        /// The device's bottom is at the screen's left.
        case bottomLeft
        /// The device's bottom is at the screen's right.
        case bottomRight

        /// A vector in the device's frame, in the screen's: x to the screen's
        /// right, y to its top.
        func onScreen(x: Double, y: Double) -> (x: Double, y: Double) {
            switch self {
            case .portrait: (x, y)
            case .upsideDown: (-x, -y)
            case .bottomLeft: (y, -x)
            case .bottomRight: (-y, x)
            }
        }
    }

    private var facing = Facing.portrait
    /// Samples since the screen's turn was last read: it is asked of UIKit
    /// twice a second, not twenty times.
    private var samplesSinceFacing = Int.max

    private var rest: (x: Double, y: Double)?
    private var users = 0
    #if os(iOS)
        private let manager = CMMotionManager()
    #endif

    /// Balanced by ``release()``. A backdrop calls this on appear. A Mac
    /// has no tilt; the scene stays still there.
    ///
    /// The accelerometer alone, at 20 Hz: the parallax only needs gravity's
    /// direction, and the fused `deviceMotion` feed keeps the gyroscope
    /// powered for the whole time a decorated skin is on screen. Gravity is
    /// separated from hand motion by the low-pass in ``ingest(x:y:)``.
    func retain() {
        users += 1
        #if os(iOS)
            guard users == 1, manager.isAccelerometerAvailable, !manager.isAccelerometerActive else { return }
            manager.accelerometerUpdateInterval = 1 / 20
            manager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let self, let a = data?.acceleration else { return }
                MainActor.assumeIsolated { self.ingest(x: a.x, y: a.y) }
            }
        #endif
    }

    func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        #if os(iOS)
            manager.stopAccelerometerUpdates()
        #endif
        rest = nil
        gravity = nil
        tilt = .zero
        samplesSinceFacing = .max
    }

    #if os(iOS)
        /// The turn of the scene in front.
        private static func currentFacing() -> Facing {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            return switch scene?.effectiveGeometry.interfaceOrientation {
            case .portraitUpsideDown: .upsideDown
            case .landscapeLeft: .bottomLeft
            case .landscapeRight: .bottomRight
            default: .portrait
            }
        }
    #endif

    /// Raw acceleration smoothed into a gravity estimate (≈0.15 s to settle),
    /// so a footstep or a tap reads as a nudge, not a lurch.
    private var gravity: (x: Double, y: Double)?

    private func ingest(x deviceX: Double, y deviceY: Double) {
        #if os(iOS)
            if samplesSinceFacing >= 10 {
                samplesSinceFacing = 0
                let now = Self.currentFacing()
                if now != facing {
                    // The frame turned under the reference: start it again
                    // rather than read the turn as a tilt.
                    facing = now
                    rest = nil
                    gravity = nil
                }
            }
            samplesSinceFacing += 1
        #endif
        let (rawX, rawY) = facing.onScreen(x: deviceX, y: deviceY)
        let g = gravity.map { (x: $0.x + (rawX - $0.x) * 0.3, y: $0.y + (rawY - $0.y) * 0.3) } ?? (x: rawX, y: rawY)
        gravity = g
        let x = g.x, y = g.y
        guard let rest else {
            rest = (x, y)
            return
        }
        // Slow reference (≈3 s to settle), fast signal.
        let ax = rest.x + (x - rest.x) * 0.012
        let ay = rest.y + (y - rest.y) * 0.012
        self.rest = (ax, ay)
        let dx = min(1, max(-1, (x - ax) * 3.2))
        let dy = min(1, max(-1, (y - ay) * 3.2))
        let next = CGPoint(x: tilt.x + (dx - tilt.x) * 0.25, y: tilt.y + (dy - tilt.y) * 0.25)
        if abs(next.x - tilt.x) > 0.002 || abs(next.y - tilt.y) > 0.002 { tilt = next }
    }
}
