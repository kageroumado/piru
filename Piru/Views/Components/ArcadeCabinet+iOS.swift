import QuartzCore
import SwiftUI
import UIKit

/// The round's clock while you play: the display's own frames, asked for at
/// 60 a second, each dated for the moment it will be on screen. A
/// `TimelineView` counts its dates on a grid of its own from when it
/// appeared, and nothing ties that grid to the display's refresh: a frame
/// that falls on the wrong side of a refresh is held and the next one carries
/// two steps, and on ProMotion a step can be shown for 8 ms and the next for
/// 25. A link's frames are the display's, so every step is on screen as long
/// as the one before it.
@Observable @MainActor
final class ArcadeFrameClock: NSObject {
    /// When the frame being drawn will be shown, as seconds since the
    /// reference date: the clock the backdrop stepped the round by before it
    /// was handed over.
    private(set) var date = Date.now.timeIntervalSinceReferenceDate
    @ObservationIgnored private var link: CADisplayLink?
    /// From the link's clock to the wall's, read once when it starts. Read
    /// every frame, the two clocks' jitter would come back into the steps.
    @ObservationIgnored private var offset = 0.0

    func start() {
        guard link == nil else { return }
        offset = Date.now.timeIntervalSinceReferenceDate - CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        // 60 Hz is the arcade's own rate; ProMotion's 120 doubles the work
        // and the round looks no different.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The link holds its target, so the clock lives until this is called.
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc
    private func frame(_ link: CADisplayLink) {
        date = link.targetTimestamp + offset
    }
}

/// Another finger while one is steering. A quick tap rolls; held past a
/// beat, it is focus until it lifts. SwiftUI's drag follows one finger, so
/// this is a UIKit recognizer run alongside it, watching for every finger
/// that lands or lifts while another is down.
struct ArcadeSecondFinger: UIGestureRecognizerRepresentable {
    let tap: () -> Void
    let hold: (Bool) -> Void

    /// Longer than a tap, shorter than a thought.
    static let holdAfter: Duration = .milliseconds(180)

    final class Recognizer: UIGestureRecognizer {
        var extraDown: (() -> Void)?
        var extraUp: (() -> Void)?
        private var down = 0

        override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
            let before = down
            down += touches.count
            // Every finger past the first one down is an extra.
            let extra = max(0, down - max(before, 1))
            guard extra > 0 else { return }
            for _ in 0 ..< extra {
                extraDown?()
            }
            state = state == .possible ? .began : .changed
        }

        override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent) {
            lift(touches)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent) {
            lift(touches)
        }

        private func lift(_ touches: Set<UITouch>) {
            let before = down
            down = max(0, down - touches.count)
            // Fingers lifted while more than one was down were extras.
            for _ in 0 ..< min(touches.count, max(0, before - 1)) {
                extraUp?()
            }
            guard down == 0 else { return }
            state = state == .possible ? .failed : .ended
        }

        override func reset() {
            down = 0
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var tap: () -> Void = {}
        var hold: (Bool) -> Void = { _ in }
        /// Bumped by every press, so a timer from an older one is ignored.
        private var press = 0
        private var holding = false
        private var pressed = false

        func down() {
            press += 1
            let this = press
            Task { @MainActor in
                try? await Task.sleep(for: ArcadeSecondFinger.holdAfter)
                guard this == self.press, !self.holding, self.pressed else { return }
                self.holding = true
                self.hold(true)
            }
            pressed = true
        }

        func up() {
            pressed = false
            if holding {
                holding = false
                hold(false)
            } else {
                press += 1
                tap()
            }
        }

        /// The steering drag keeps going underneath.
        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            true
        }
    }

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
        let coordinator = context.coordinator
        coordinator.tap = tap
        coordinator.hold = hold
        recognizer.extraDown = { coordinator.down() }
        recognizer.extraUp = { coordinator.up() }
    }
}
