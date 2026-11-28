import Foundation

/// How one logged dose enters and leaves the body: a first-order elimination rate
/// and one or more release inputs, each a share of the dose that starts after a lag.
///
/// An immediate-release dose is one first-order input with no lag, which is exactly
/// the one-compartment Bateman model of ``PKModel``. An extended-release product sums
/// several inputs on the same elimination: Concerta is a fast overcoat plus an
/// osmotic core releasing at a steady rate, Ritalin LA two first-order bead
/// populations four hours apart. Every body-load figure for a dose (the In Your Body
/// curve, the mg still in the body, the clear time) reads one value of this type, so
/// none can draw a different release than another.
///
/// Amounts are fractions of the dose. ``concentration(at:)`` is the share in the
/// central compartment (multiply by `F·dose/Vd` for a concentration);
/// ``fractionRemaining(at:)`` also counts what is still waiting to be released or
/// absorbed.
nonisolated struct DoseKinetics: Hashable, Sendable {
    nonisolated struct Input: Hashable, Sendable {
        nonisolated enum Release: Hashable, Sendable {
            /// Absorbed like an immediate-release tablet, at rate `ka` per minute.
            case firstOrder(ka: Double)
            /// Released at a constant rate across `minutes`, each released share
            /// entering the blood as it leaves the tablet.
            case zeroOrder(minutes: Double)
        }

        /// The share of the dose this input carries, in `(0, 1]`.
        let fraction: Double
        /// Minutes after the dose before this input begins to release.
        let lagMinutes: Double
        let release: Release
    }

    /// Elimination rate constant, per minute.
    let ke: Double
    /// The release inputs, their fractions summing to 1.
    let inputs: [Input]

    /// Inputs are rescaled so their fractions sum to 1 (a 1:1:1 bead split authored
    /// as thirds sums to 0.999); non-positive fractions are dropped.
    init(ke: Double, inputs: [Input]) {
        self.ke = ke
        let kept = inputs.filter { $0.fraction > 0 }
        let total = kept.reduce(0) { $0 + $1.fraction }
        self.inputs = total > 0
            ? kept.map { Input(fraction: $0.fraction / total, lagMinutes: max(0, $0.lagMinutes), release: $0.release) }
            : []
    }

    /// One first-order input with no lag: the plain one-compartment oral model.
    static func immediate(ke: Double, ka: Double) -> DoseKinetics {
        DoseKinetics(ke: ke, inputs: [Input(fraction: 1, lagMinutes: 0, release: .firstOrder(ka: ka))])
    }

    /// The single `ka` when this is the plain one-compartment model, else `nil`.
    /// Lets the closed forms in ``PKModel`` answer the common case exactly.
    private var immediateKa: Double? {
        guard inputs.count == 1, let only = inputs.first, only.lagMinutes == 0,
              case let .firstOrder(ka) = only.release else { return nil }
        return ka
    }

    // MARK: - Amounts

    /// The share of the dose in the central compartment `minutes` after it.
    func concentration(at minutes: Double) -> Double {
        guard minutes >= 0, ke > 0 else { return 0 }
        if let ka = immediateKa { return PKModel.concentration(at: minutes, ke: ke, ka: ka) }
        return inputs.reduce(0) { sum, input in
            let t = minutes - input.lagMinutes
            guard t >= 0 else { return sum }
            return sum + input.fraction * Self.central(at: t, ke: ke, release: input.release)
        }
    }

    /// The share of the dose still in the body `minutes` after it: what has not yet
    /// been released or absorbed plus what circulates. Never rises.
    func fractionRemaining(at minutes: Double) -> Double {
        guard minutes >= 0, ke > 0 else { return 1 }
        if let ka = immediateKa { return PKModel.fractionRemainingInBody(at: minutes, ke: ke, ka: ka) }
        let total = inputs.reduce(0) { sum, input in
            let t = minutes - input.lagMinutes
            guard t >= 0 else { return sum + input.fraction }
            return sum + input.fraction * Self.remaining(at: t, ke: ke, release: input.release)
        }
        return min(1, max(0, total))
    }

    /// Minutes after the dose at which ``fractionRemaining(at:)`` first falls to
    /// `fraction`; `nil` when `ke` is not positive or `fraction` is outside `(0, 1)`.
    func minutesUntilRemaining(_ fraction: Double) -> Double? {
        if let ka = immediateKa { return PKModel.minutesUntilRemaining(fraction, ke: ke, ka: ka) }
        guard ke > 0, fraction > 0, fraction < 1, !inputs.isEmpty else { return nil }
        var lo = 0.0
        var hi = releaseEndMinutes + log(2) / ke
        var doublings = 0
        while fractionRemaining(at: hi) > fraction {
            lo = hi
            hi *= 2
            doublings += 1
            if doublings > 60 { return nil }
        }
        for _ in 0 ..< 60 where hi - lo > 0.5 {
            let mid = (lo + hi) / 2
            if fractionRemaining(at: mid) > fraction { lo = mid } else { hi = mid }
        }
        return hi
    }

    // MARK: - Peak and tail

    /// Minutes after which no input is still rising: past it the central amount only
    /// falls. A first-order input rises until its own Tmax, a zero-order one until its
    /// release window closes.
    var releaseEndMinutes: Double {
        inputs.map { input -> Double in
            switch input.release {
            case let .firstOrder(ka): input.lagMinutes + PKModel.tmax(ke: ke, ka: ka)
            case let .zeroOrder(minutes): input.lagMinutes + minutes
            }
        }.max() ?? 0
    }

    /// When the central amount peaks, in minutes after the dose.
    var peakMinutes: Double {
        if let ka = immediateKa { return PKModel.tmax(ke: ke, ka: ka) }
        let end = releaseEndMinutes
        guard end > 0 else { return 0 }
        // The sum of humps can have several local maxima, so scan the rising span
        // coarsely, then refine around the best sample.
        let steps = 400
        let step = end / Double(steps)
        var best = 0.0
        var bestValue = -1.0
        for i in 0 ... steps {
            let t = Double(i) * step
            let value = concentration(at: t)
            if value > bestValue { best = t; bestValue = value }
        }
        var lo = max(0, best - step), hi = min(end, best + step)
        for _ in 0 ..< 40 where hi - lo > 0.1 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if concentration(at: a) < concentration(at: b) { lo = a } else { hi = b }
        }
        return (lo + hi) / 2
    }

    /// The peak central amount.
    var peakConcentration: Double {
        concentration(at: peakMinutes)
    }

    /// Minutes after the dose at which the central amount has fallen to `fraction` of
    /// its peak for good, searched past the last rising input up to `maxMinutes`.
    func minutesUntilConcentration(_ fraction: Double, maxMinutes: Double = 50_000) -> Double {
        if let ka = immediateKa { return PKModel.timeToFraction(fraction, ke: ke, ka: ka, maxMinutes: maxMinutes) }
        let peakTime = peakMinutes
        let peak = concentration(at: peakTime)
        guard peak > 0 else { return 0 }
        let target = peak * fraction
        var lo = max(peakTime, releaseEndMinutes)
        var hi = max(lo, maxMinutes)
        guard concentration(at: lo) > target else { return lo }
        for _ in 0 ..< 100 where hi - lo >= 0.1 {
            let mid = (lo + hi) / 2
            if concentration(at: mid) > target { lo = mid } else { hi = mid }
        }
        return hi
    }

    // MARK: - One input

    /// Central amount per unit of an input, `t` minutes after its lag.
    private static func central(at t: Double, ke: Double, release: Input.Release) -> Double {
        switch release {
        case let .firstOrder(ka):
            return PKModel.concentration(at: t, ke: ke, ka: ka)
        case let .zeroOrder(window):
            guard window > 0 else { return exp(-ke * t) }
            if t <= window { return (1 - exp(-ke * t)) / (ke * window) }
            return (1 - exp(-ke * window)) / (ke * window) * exp(-ke * (t - window))
        }
    }

    /// Body amount (unreleased plus central) per unit of an input, `t` minutes after its lag.
    private static func remaining(at t: Double, ke: Double, release: Input.Release) -> Double {
        switch release {
        case let .firstOrder(ka):
            return PKModel.fractionRemainingInBody(at: t, ke: ke, ka: ka)
        case let .zeroOrder(window):
            guard window > 0 else { return exp(-ke * t) }
            let unreleased = t < window ? 1 - t / window : 0
            return unreleased + central(at: t, ke: ke, release: release)
        }
    }
}
