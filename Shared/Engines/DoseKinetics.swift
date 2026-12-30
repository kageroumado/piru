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
/// A capacity-limited substance (alcohol) carries ``zeroOrder`` in place of `ke` and
/// the inputs: its clearing enzyme runs at a fixed mass per minute, so how long a
/// dose lasts depends on its size and no half-life exists to describe it.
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

    /// One dose of a substance cleared at a fixed mass per minute: first-order
    /// absorption into a body that removes ``PKModel/ZeroOrderKinetics/vmaxMgPerMin``
    /// whatever the level (``PKModel/zeroOrderBodyContent(doseMg:at:kinetics:)``).
    nonisolated struct ZeroOrderElimination: Hashable, Sendable {
        let kinetics: PKModel.ZeroOrderKinetics
        let doseMg: Double
        /// Flat-rate consumption span in minutes; `0` for a bolus dose.
        let consumptionDurationMinutes: Double

        init(kinetics: PKModel.ZeroOrderKinetics, doseMg: Double, consumptionDurationMinutes: Double = 0) {
            self.kinetics = kinetics
            self.doseMg = doseMg
            self.consumptionDurationMinutes = max(0, consumptionDurationMinutes)
        }

        /// The absorbed amount, mg: the share every fraction is of.
        private var absorbedMg: Double {
            kinetics.bioavailability * doseMg
        }

        private var singleDoseCourse: PKModel.ZeroOrderCourse {
            let origin = Date(timeIntervalSinceReferenceDate: 0)
            let end = consumptionDurationMinutes > 0 ? origin.addingTimeInterval(consumptionDurationMinutes * 60) : nil
            return PKModel.ZeroOrderCourse(
                doses: [.init(timestamp: origin, amountMg: doseMg, endTime: end)],
                kinetics: kinetics,
            )
        }

        func central(at minutes: Double) -> Double {
            guard absorbedMg > 0, minutes >= 0 else { return 0 }
            if consumptionDurationMinutes > 0 {
                let date = Date(timeIntervalSinceReferenceDate: minutes * 60)
                return singleDoseCourse.content(at: date).circulatingMg / absorbedMg
            }
            return PKModel.zeroOrderBodyContent(doseMg: doseMg, at: minutes, kinetics: kinetics) / absorbedMg
        }

        /// Mass inside the body (gut + circulation), excluding any unconsumed
        /// share of an in-progress drink, as a fraction of the absorbed dose.
        func inBody(at minutes: Double) -> Double {
            guard absorbedMg > 0, minutes > 0 else { return 0 }
            if consumptionDurationMinutes > 0 {
                let date = Date(timeIntervalSinceReferenceDate: minutes * 60)
                return min(1, max(0, singleDoseCourse.content(at: date).inBodyMg / absorbedMg))
            }
            return remaining(at: minutes)
        }

        /// Still unconsumed or in the gut plus in circulation. Never rises.
        func remaining(at minutes: Double) -> Double {
            guard minutes >= 0 else { return 1 }
            if consumptionDurationMinutes > 0 {
                guard absorbedMg > 0 else { return 0 }
                let date = Date(timeIntervalSinceReferenceDate: minutes * 60)
                return min(1, max(0, singleDoseCourse.content(at: date).remainingMg / absorbedMg))
            }
            return min(1, max(0, exp(-kinetics.ka * minutes) + central(at: minutes)))
        }

        var peakMinutes: Double {
            PKModel.ZeroOrderCourse.singleDosePeakMinutes(
                doseMg: doseMg,
                kinetics: kinetics,
                consumptionDurationMinutes: consumptionDurationMinutes,
            )
        }

        /// Past this the dose is gone: consumption span plus linear clearance of the
        /// whole absorbed amount, five absorption time constants, and an hour of margin.
        var clearBoundMinutes: Double {
            guard kinetics.vmaxMgPerMin > 0, kinetics.ka > 0 else { return 0 }
            return consumptionDurationMinutes + absorbedMg / kinetics.vmaxMgPerMin + 5 / kinetics.ka + 60
        }

        func minutesUntilRemaining(_ fraction: Double) -> Double? {
            guard fraction > 0, fraction < 1, clearBoundMinutes > 0 else { return nil }
            var lo = 0.0
            var hi = clearBoundMinutes
            guard remaining(at: hi) <= fraction else { return nil }
            for _ in 0 ..< 60 where hi - lo > 0.5 {
                let mid = (lo + hi) / 2
                if remaining(at: mid) > fraction { lo = mid } else { hi = mid }
            }
            return hi
        }
    }

    /// Elimination rate constant, per minute. Zero for a ``zeroOrder`` dose.
    let ke: Double
    /// The release inputs, their fractions summing to 1. Empty for a ``zeroOrder`` dose.
    let inputs: [Input]
    /// Flat-rate consumption span in minutes; `0` for a bolus dose taken all at once.
    let consumptionDurationMinutes: Double
    /// Set for a substance cleared at a fixed mass per minute; every figure then
    /// reads it in place of `ke` and the inputs.
    let zeroOrder: ZeroOrderElimination?

    /// Minutes after which no input is still rising: past it the central amount only
    /// falls. A first-order input rises until its own Tmax, a zero-order one until its
    /// release window closes.
    let releaseEndMinutes: Double

    /// When the central amount peaks, in minutes after the dose.
    ///
    /// A sum of humps can have several local maxima, so for a multi-input release
    /// this is a 400-sample scan of the rising span plus a ternary refine — about
    /// 480 ``concentration(at:)`` evaluations. Every figure that needs it reads it
    /// several times, so it is solved here and kept. Like ``releaseEndMinutes`` it
    /// is a function of the inputs, so two doses that compare equal on them carry
    /// the same value and `==` is unaffected.
    let peakMinutes: Double

    /// Inputs are rescaled so their fractions sum to 1 (a 1:1:1 bead split authored
    /// as thirds sums to 0.999); non-positive fractions are dropped.
    init(ke: Double, inputs: [Input], consumptionDurationMinutes: Double = 0) {
        self.ke = ke
        let kept = inputs.filter { $0.fraction > 0 }
        let total = kept.reduce(0) { $0 + $1.fraction }
        let scaled: [Input] = total > 0
            ? kept.map { Input(fraction: $0.fraction / total, lagMinutes: max(0, $0.lagMinutes), release: $0.release) }
            : []
        let consumption = max(0, consumptionDurationMinutes)
        let releaseEnd = Self.releaseEnd(ke: ke, inputs: scaled, consumption: consumption, zeroOrder: nil)
        self.inputs = scaled
        self.consumptionDurationMinutes = consumption
        zeroOrder = nil
        releaseEndMinutes = releaseEnd
        peakMinutes = Self.peak(
            ke: ke, inputs: scaled, consumption: consumption, zeroOrder: nil, releaseEnd: releaseEnd,
        )
    }

    private init(zeroOrder: ZeroOrderElimination) {
        ke = 0
        inputs = []
        consumptionDurationMinutes = zeroOrder.consumptionDurationMinutes
        // A fixed-rate clearance has one closed-form peak, and nothing rises past it.
        let peakT = zeroOrder.peakMinutes
        self.zeroOrder = zeroOrder
        releaseEndMinutes = peakT
        peakMinutes = peakT
    }

    /// One first-order input with no lag: the plain one-compartment oral model.
    static func immediate(ke: Double, ka: Double, consumptionDurationMinutes: Double = 0) -> DoseKinetics {
        DoseKinetics(
            ke: ke,
            inputs: [Input(fraction: 1, lagMinutes: 0, release: .firstOrder(ka: ka))],
            consumptionDurationMinutes: consumptionDurationMinutes,
        )
    }

    /// A `doseMg` dose of a substance cleared at a fixed mass per minute.
    static func zeroOrder(
        _ kinetics: PKModel.ZeroOrderKinetics,
        doseMg: Double,
        consumptionDurationMinutes: Double = 0,
    ) -> DoseKinetics {
        DoseKinetics(zeroOrder: ZeroOrderElimination(
            kinetics: kinetics,
            doseMg: doseMg,
            consumptionDurationMinutes: consumptionDurationMinutes,
        ))
    }

    /// The single `ka` when this is the plain bolus one-compartment model, else `nil`.
    /// Lets the closed forms in ``PKModel`` answer the common case exactly. Those
    /// closed forms assume absorption outpaces elimination, so a lone input slower
    /// than `ke` (flip-flop) or a spread consumption takes the general path instead.
    private var immediateKa: Double? {
        Self.immediateKa(ke: ke, inputs: inputs, consumption: consumptionDurationMinutes)
    }

    /// ``immediateKa``, from the fields alone, so ``init(ke:inputs:consumptionDurationMinutes:)``
    /// can solve the peak before `self` exists.
    private static func immediateKa(ke: Double, inputs: [Input], consumption: Double) -> Double? {
        guard consumption == 0, inputs.count == 1, let only = inputs.first, only.lagMinutes == 0,
              case let .firstOrder(ka) = only.release, ka > ke else { return nil }
        return ka
    }

    // MARK: - Amounts

    /// The share of the dose in the central compartment `minutes` after it.
    func concentration(at minutes: Double) -> Double {
        Self.concentration(
            at: minutes, ke: ke, inputs: inputs, consumption: consumptionDurationMinutes, zeroOrder: zeroOrder,
        )
    }

    /// ``concentration(at:)``, from the fields alone, so
    /// ``init(ke:inputs:consumptionDurationMinutes:)`` can solve the peak before `self` exists.
    private static func concentration(
        at minutes: Double, ke: Double, inputs: [Input], consumption: Double, zeroOrder: ZeroOrderElimination?,
    ) -> Double {
        if let zeroOrder { return minutes >= 0 ? zeroOrder.central(at: minutes) : 0 }
        guard minutes >= 0, ke > 0 else { return 0 }
        if let ka = Self.immediateKa(ke: ke, inputs: inputs, consumption: consumption) {
            return PKModel.concentration(at: minutes, ke: ke, ka: ka)
        }
        return inputs.reduce(0) { sum, input in
            let t = minutes - input.lagMinutes
            guard t >= 0 else { return sum }
            return sum + input.fraction * Self.central(at: t, ke: ke, release: input.release, consumption: consumption)
        }
    }

    /// The share of the dose currently inside the body `minutes` after start
    /// (gut/unreleased + circulating), excluding any portion of an over-time
    /// intake that has not yet been consumed. Equals ``fractionRemaining(at:)``
    /// for bolus doses and once consumption finishes.
    func fractionInBody(at minutes: Double) -> Double {
        if let zeroOrder { return zeroOrder.inBody(at: minutes) }
        guard minutes >= 0, ke > 0 else { return 0 }
        guard consumptionDurationMinutes > 0 else { return fractionRemaining(at: minutes) }
        guard minutes > 0 else { return 0 }
        let unconsumed = minutes < consumptionDurationMinutes
            ? 1 - minutes / consumptionDurationMinutes
            : 0
        return min(1, max(0, fractionRemaining(at: minutes) - unconsumed))
    }

    /// The share of the dose still not eliminated `minutes` after start: what
    /// has not yet been consumed, released, or absorbed plus what circulates.
    /// Monotone non-increasing from 1 to 0.
    func fractionRemaining(at minutes: Double) -> Double {
        if let zeroOrder { return zeroOrder.remaining(at: minutes) }
        guard minutes >= 0, ke > 0 else { return 1 }
        if let ka = immediateKa { return PKModel.fractionRemainingInBody(at: minutes, ke: ke, ka: ka) }
        let total = inputs.reduce(0) { sum, input in
            let t = minutes - input.lagMinutes
            guard t >= 0 else { return sum + input.fraction }
            return sum + input.fraction * Self.remaining(at: t, ke: ke, release: input.release, consumption: consumptionDurationMinutes)
        }
        return min(1, max(0, total))
    }

    /// Minutes after the dose at which ``fractionRemaining(at:)`` first falls to
    /// `fraction`; `nil` when `ke` is not positive or `fraction` is outside `(0, 1)`.
    func minutesUntilRemaining(_ fraction: Double) -> Double? {
        if let zeroOrder { return zeroOrder.minutesUntilRemaining(fraction) }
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

    /// ``releaseEndMinutes``, from the fields alone, so
    /// ``init(ke:inputs:consumptionDurationMinutes:)`` can solve it before `self` exists.
    private static func releaseEnd(
        ke: Double, inputs: [Input], consumption: Double, zeroOrder: ZeroOrderElimination?,
    ) -> Double {
        if let zeroOrder { return zeroOrder.peakMinutes }
        let base = inputs.map { input -> Double in
            switch input.release {
            case let .firstOrder(ka): input.lagMinutes + Self.firstOrderPeak(ke: ke, ka: ka)
            case let .zeroOrder(minutes): input.lagMinutes + minutes
            }
        }.max() ?? 0
        return base + consumption
    }

    /// ``peakMinutes``, from the fields alone, so
    /// ``init(ke:inputs:consumptionDurationMinutes:)`` can solve it before `self` exists.
    private static func peak(
        ke: Double, inputs: [Input], consumption: Double, zeroOrder: ZeroOrderElimination?, releaseEnd end: Double,
    ) -> Double {
        if let zeroOrder { return zeroOrder.peakMinutes }
        if let ka = Self.immediateKa(ke: ke, inputs: inputs, consumption: consumption) {
            return PKModel.tmax(ke: ke, ka: ka)
        }
        guard end > 0 else { return 0 }
        func sample(at minutes: Double) -> Double {
            Self.concentration(at: minutes, ke: ke, inputs: inputs, consumption: consumption, zeroOrder: zeroOrder)
        }
        // The sum of humps can have several local maxima, so scan the rising span
        // coarsely, then refine around the best sample.
        let steps = 400
        let step = end / Double(steps)
        var best = 0.0
        var bestValue = -1.0
        for i in 0 ... steps {
            let t = Double(i) * step
            let value = sample(at: t)
            if value > bestValue { best = t; bestValue = value }
        }
        var lo = max(0, best - step), hi = min(end, best + step)
        for _ in 0 ..< 40 where hi - lo > 0.1 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if sample(at: a) < sample(at: b) { lo = a } else { hi = b }
        }
        return (lo + hi) / 2
    }

    /// Minutes after the dose past which nothing worth drawing is left: `halfLives`
    /// half-lives after the last input stops rising, or for a ``zeroOrder`` dose the
    /// time its fixed-rate clearance needs, whatever `halfLives` says.
    ///
    /// A half-life here is the slowest terminal one: elimination's, unless a
    /// first-order input absorbs more slowly than the drug is cleared (a prodrug
    /// converted in the gut), when that input's absorption sets the decline.
    func tailMinutes(halfLives: Double) -> Double {
        if let zeroOrder { return zeroOrder.clearBoundMinutes }
        guard ke > 0 else { return releaseEndMinutes }
        return log(2) / terminalRate * halfLives + releaseEndMinutes
    }

    /// The slowest rate the central amount falls at once every input has stopped
    /// rising: `ke`, or a first-order input's `ka` when that is slower (flip-flop).
    var terminalRate: Double {
        inputs.reduce(ke) { slowest, input in
            guard case let .firstOrder(ka) = input.release, ka > 0 else { return slowest }
            return min(slowest, ka)
        }
    }

    /// The peak central amount.
    var peakConcentration: Double {
        concentration(at: peakMinutes)
    }

    /// Minutes after the dose at which the central amount has fallen to `fraction` of
    /// its peak for good, searched past the last rising input up to `maxMinutes`
    /// (defaulting to at least 8 half-lives so weekly-dosed drugs are never clipped).
    func minutesUntilConcentration(_ fraction: Double, maxMinutes: Double? = nil) -> Double {
        let upper = maxMinutes ?? max(50_000, tailMinutes(halfLives: 8))
        if let ka = immediateKa { return PKModel.timeToFraction(fraction, ke: ke, ka: ka, maxMinutes: upper) }
        let peakTime = peakMinutes
        let peak = concentration(at: peakTime)
        guard peak > 0 else { return 0 }
        let target = peak * fraction
        var lo = max(peakTime, releaseEndMinutes)
        var hi = max(lo, upper)
        guard concentration(at: lo) > target else { return lo }
        for _ in 0 ..< 100 where hi - lo >= 0.1 {
            let mid = (lo + hi) / 2
            if concentration(at: mid) > target { lo = mid } else { hi = mid }
        }
        return hi
    }

    // MARK: - One input

    /// Minutes after its lag at which a first-order input alone peaks:
    /// `ln(ka/ke)/(ka−ke)`, which holds whichever rate is the faster, unlike
    /// ``PKModel/tmax(ke:ka:)``, which answers 0 when absorption is the slower.
    static func firstOrderPeak(ke: Double, ka: Double) -> Double {
        guard ka > 0, ke > 0 else { return 0 }
        if abs(ka - ke) < 1e-10 { return 1 / ke }
        return log(ka / ke) / (ka - ke)
    }

    /// Central amount per unit of an input, `t` minutes after its lag, convolved
    /// uniformly over `consumption` minutes (`0` for a bolus).
    private static func central(at t: Double, ke: Double, release: Input.Release, consumption: Double) -> Double {
        guard consumption > 0 else { return bolusCentral(at: t, ke: ke, release: release) }
        switch release {
        case let .firstOrder(ka):
            guard ka > 0, ke > 0, t > 0 else { return 0 }
            let hi = firstOrderCentralIntegral(t, ke: ke, ka: ka)
            let lo = t > consumption ? firstOrderCentralIntegral(t - consumption, ke: ke, ka: ka) : 0
            return max(0, (hi - lo) / consumption)
        case .zeroOrder:
            let steps = 16
            var sum = 0.0
            for k in 0 ..< steps {
                let u = t - (Double(k) + 0.5) / Double(steps) * consumption
                if u >= 0 { sum += bolusCentral(at: u, ke: ke, release: release) }
            }
            return sum / Double(steps)
        }
    }

    /// Body amount (unconsumed + unreleased + central) per unit of an input,
    /// `t` minutes after its lag, convolved uniformly over `consumption` minutes.
    private static func remaining(at t: Double, ke: Double, release: Input.Release, consumption: Double) -> Double {
        guard consumption > 0 else { return bolusRemaining(at: t, ke: ke, release: release) }
        switch release {
        case let .firstOrder(ka):
            guard ka > 0, ke > 0 else { return 1 }
            guard t > 0 else { return 1 }
            if t < consumption {
                let unconsumed = 1 - t / consumption
                return min(1, max(0, unconsumed + firstOrderRemainingIntegral(t, ke: ke, ka: ka) / consumption))
            }
            let hi = firstOrderRemainingIntegral(t, ke: ke, ka: ka)
            let lo = firstOrderRemainingIntegral(t - consumption, ke: ke, ka: ka)
            return min(1, max(0, (hi - lo) / consumption))
        case .zeroOrder:
            let steps = 16
            var sum = 0.0
            for k in 0 ..< steps {
                let u = t - (Double(k) + 0.5) / Double(steps) * consumption
                sum += u >= 0 ? bolusRemaining(at: u, ke: ke, release: release) : 1
            }
            return min(1, max(0, sum / Double(steps)))
        }
    }

    /// Antiderivative of `PKModel.concentration(at: u, ke: ke, ka: ka)` from 0 to `u`.
    private static func firstOrderCentralIntegral(_ u: Double, ke: Double, ka: Double) -> Double {
        guard u > 0 else { return 0 }
        if abs(ka - ke) < 1e-10 {
            return (1 - (1 + ke * u) * exp(-ke * u)) / ke
        }
        return (ka / (ka - ke)) * ((1 - exp(-ke * u)) / ke - (1 - exp(-ka * u)) / ka)
    }

    /// Antiderivative of `PKModel.fractionRemainingInBody(at: u, ke: ke, ka: ka)` from 0 to `u`.
    private static func firstOrderRemainingIntegral(_ u: Double, ke: Double, ka: Double) -> Double {
        guard u > 0 else { return 0 }
        if abs(ka - ke) < 1e-10 {
            return (2 - (2 + ke * u) * exp(-ke * u)) / ke
        }
        return (ka / ke * (1 - exp(-ke * u)) - ke / ka * (1 - exp(-ka * u))) / (ka - ke)
    }

    /// Central amount per unit of a bolus input, `t` minutes after its lag.
    private static func bolusCentral(at t: Double, ke: Double, release: Input.Release) -> Double {
        switch release {
        case let .firstOrder(ka):
            return PKModel.concentration(at: t, ke: ke, ka: ka)
        case let .zeroOrder(window):
            guard window > 0 else { return exp(-ke * t) }
            if t <= window { return (1 - exp(-ke * t)) / (ke * window) }
            return (1 - exp(-ke * window)) / (ke * window) * exp(-ke * (t - window))
        }
    }

    /// Body amount (unreleased plus central) per unit of a bolus input, `t` minutes after its lag.
    private static func bolusRemaining(at t: Double, ke: Double, release: Input.Release) -> Double {
        switch release {
        case let .firstOrder(ka):
            return PKModel.fractionRemainingInBody(at: t, ke: ke, ka: ka)
        case let .zeroOrder(window):
            guard window > 0 else { return exp(-ke * t) }
            let unreleased = t < window ? 1 - t / window : 0
            return unreleased + bolusCentral(at: t, ke: ke, release: release)
        }
    }
}
