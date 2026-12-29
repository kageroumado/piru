import Foundation

/// The fixed-tick clock a round steps by: frame dates in, a whole number of
/// ticks out, so the same seed and the same inputs play out the same way
/// whatever the frame rate. A gap after the app was away is capped at a
/// quarter second, not replayed.
///
/// A frame that lands within a quarter tick of a whole number of ticks takes
/// exactly that many and owes nothing: a display's frames are a hair long or
/// short of a sixtieth, and a remainder carried between them would make one
/// frame take no step and the next take two.
struct ArcadeTimestep {
    private var lastDate: Double
    /// Time owed that did not make a whole tick.
    private var pending = 0.0

    init(startingAt date: Double) {
        lastDate = date
    }

    /// The ticks of `tick` seconds owed at `date`; none while `paused`, which
    /// also forgives what was owed.
    mutating func ticks(upTo date: Double, tick: Double, paused: Bool) -> Int {
        pending += min(0.25, max(0, date - lastDate))
        lastDate = date
        guard !paused else {
            pending = 0
            return 0
        }
        let owed = pending / tick, whole = owed.rounded()
        if abs(owed - whole) < 0.25 {
            pending = 0
            return Int(whole)
        }
        let steps = Int(owed)
        pending -= Double(steps) * tick
        return steps
    }
}
