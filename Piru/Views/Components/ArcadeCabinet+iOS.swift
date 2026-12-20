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
