import Foundation

/// A product's measured time course of effect: how strong the effect is at each
/// hour after a dose, relative to its own peak (1), as a laboratory-classroom
/// study measured it (`product_effect_course`). An extended-release product drawn
/// from it follows the study's curve (Concerta still climbing at 6 h, Metadate CD
/// peaking at 3 h and gone by 12 h) rather than the one-hump envelope of its
/// labeled duration.
///
/// Between measured points the curve is a monotone cubic (Fritsch–Carlson), so it
/// passes through every point and adds no peak or dip the data do not have. Past the
/// last point nothing was measured, so the curve leaves along the product's effect
/// envelope: the falling side of the envelope's own curve, entered at the height the
/// last point reached (``fallSigma``, ``fallExponent``). The measured values already
/// carry acute tolerance, so no tolerance gate applies on top of them.
///
/// The course is the effect side only. How the dose enters the blood is the separate
/// `ProductRelease`, and the two are never derived from each other.
nonisolated struct EffectCourse: Hashable, Sendable {
    /// One measured point: minutes after the dose and the effect there, `0...1`.
    nonisolated struct Point: Hashable, Sendable {
        let minutes: Double
        let effect: Double
    }

    /// The measured points, sorted by time, starting with the dose itself at 0.
    let points: [Point]
    /// The falling side the curve leaves on after the last point:
    /// `exp(−½·(x/σ)^p)`, `x` minutes past the envelope's crest.
    let fallSigma: Double
    let fallExponent: Double
    /// Fritsch–Carlson tangents at each point, derived from ``points``.
    private let slopes: [Double]
    /// How far past the envelope's crest the fall is entered, so it starts at the
    /// last point's height.
    private let fallEntry: Double

    /// `points` are sorted, clamped to `0...1`, and given a starting point of no
    /// effect at the dose when they lack one.
    init(points: [Point], fallSigma: Double, fallExponent: Double) {
        var sorted = points
            .filter { $0.minutes.isFinite && $0.effect.isFinite && $0.minutes >= 0 }
            .map { Point(minutes: $0.minutes, effect: min(max($0.effect, 0), 1)) }
            .sorted { $0.minutes < $1.minutes }
        if sorted.first?.minutes != 0 { sorted.insert(Point(minutes: 0, effect: 0), at: 0) }
        self.points = sorted
        self.fallSigma = max(fallSigma, 1)
        self.fallExponent = max(fallExponent, 1)
        slopes = Self.monotoneSlopes(sorted)
        let last = sorted.last?.effect ?? 0
        fallEntry = last > 0 ? self.fallSigma * pow(-2 * log(last), 1 / self.fallExponent) : 0
    }

    /// The effect at `minutes` after the dose, `0...1`.
    func value(at minutes: Double) -> Double {
        guard minutes > 0, let last = points.last else { return 0 }
        if minutes >= last.minutes { return fall(minutesPastLast: minutes - last.minutes) }
        var i = 0
        while i + 1 < points.count, points[i + 1].minutes <= minutes {
            i += 1
        }
        let a = points[i], b = points[i + 1]
        let h = b.minutes - a.minutes
        guard h > 0 else { return a.effect }
        let t = (minutes - a.minutes) / h
        let t2 = t * t, t3 = t2 * t
        let value = (2 * t3 - 3 * t2 + 1) * a.effect
            + (t3 - 2 * t2 + t) * h * slopes[i]
            + (-2 * t3 + 3 * t2) * b.effect
            + (t3 - t2) * h * slopes[i + 1]
        return min(max(value, 0), 1)
    }

    /// The minute the effect is highest.
    var peakMinutes: Double {
        points.max { $0.effect < $1.effect }?.minutes ?? 0
    }

    /// The phase boundaries this course's curve passes, at the heights the phase
    /// bell is fitted through (``TimelineCurveModel/EffectCurveParams``): onset ends
    /// where the effect first reaches the foot, come-up where it first reaches the
    /// crest, the peak where it last leaves the crest, and the offset where the fall
    /// reaches the tail. Crossings inside the measured window are read off the
    /// straight line between two points.
    var phaseBoundaries: (onsetEnd: Double, comeupEnd: Double, peakEnd: Double, offsetEnd: Double) {
        let crest = TimelineCurveModel.EffectCurveParams.crestHi
        let foot = TimelineCurveModel.EffectCurveParams.footLo
        let tail = TimelineCurveModel.EffectCurveParams.tailLo
        let peak = peakMinutes
        let onsetEnd = riseMinutes(toFraction: foot) ?? peak
        let comeupEnd = max(riseMinutes(toFraction: crest) ?? peak, onsetEnd)
        let peakEnd = max(fallMinutes(toFraction: crest), comeupEnd)
        let offsetEnd = max(fallMinutes(toFraction: tail), peakEnd)
        return (onsetEnd, comeupEnd, peakEnd, offsetEnd)
    }

    /// Minutes after the dose at which the effect falls below `fraction` of its
    /// peak for the last time: on the fall past the last point when the last point
    /// is above it, else where the measured curve last crosses it.
    func fallMinutes(toFraction fraction: Double) -> Double {
        guard let last = points.last else { return 0 }
        guard fraction > 0 else { return .infinity }
        if last.effect > fraction {
            let crossing = fallSigma * pow(-2 * log(min(fraction, 1)), 1 / fallExponent)
            return last.minutes + max(crossing - fallEntry, 0)
        }
        for i in stride(from: points.count - 2, through: 0, by: -1) where points[i].effect >= fraction {
            let a = points[i], b = points[i + 1]
            let span = a.effect - b.effect
            let t = span > 0 ? (a.effect - fraction) / span : 0
            return a.minutes + t * (b.minutes - a.minutes)
        }
        return peakMinutes
    }

    /// Minutes after the dose at which the effect first reaches `fraction` of its
    /// peak, or `nil` when it never does.
    func riseMinutes(toFraction fraction: Double) -> Double? {
        for i in 1 ..< points.count where points[i].effect >= fraction {
            let a = points[i - 1], b = points[i]
            let span = b.effect - a.effect
            let t = span > 0 ? (fraction - a.effect) / span : 1
            return a.minutes + max(0, min(1, t)) * (b.minutes - a.minutes)
        }
        return nil
    }

    private func fall(minutesPastLast elapsed: Double) -> Double {
        guard let last = points.last, last.effect > 0 else { return 0 }
        let x = fallEntry + elapsed
        return min(exp(-0.5 * pow(x / fallSigma, fallExponent)), last.effect)
    }

    /// Tangents for a monotone piecewise-cubic Hermite curve through `points`
    /// (Fritsch & Carlson 1980): zero at every local extremum and limited so no
    /// segment overshoots its endpoints.
    private static func monotoneSlopes(_ points: [Point]) -> [Double] {
        let n = points.count
        guard n > 1 else { return Array(repeating: 0, count: n) }
        var secants: [Double] = []
        for i in 0 ..< n - 1 {
            let h = points[i + 1].minutes - points[i].minutes
            secants.append(h > 0 ? (points[i + 1].effect - points[i].effect) / h : 0)
        }
        var slopes = [Double](repeating: 0, count: n)
        slopes[0] = secants[0]
        slopes[n - 1] = secants[n - 2]
        for i in 1 ..< n - 1 {
            slopes[i] = secants[i - 1] * secants[i] > 0 ? (secants[i - 1] + secants[i]) / 2 : 0
        }
        for i in 0 ..< n - 1 {
            let d = secants[i]
            if d == 0 {
                slopes[i] = 0
                slopes[i + 1] = 0
                continue
            }
            let alpha = slopes[i] / d, beta = slopes[i + 1] / d
            let norm = alpha * alpha + beta * beta
            if norm > 9 {
                let tau = 3 / norm.squareRoot()
                slopes[i] = tau * alpha * d
                slopes[i + 1] = tau * beta * d
            }
        }
        return slopes
    }
}

// MARK: - Codable

/// Encoded as two parallel arrays and the fall, the smallest form that rides inside
/// a Live Activity's 4 KB payload beside its other doses.
nonisolated extension EffectCourse: Codable {
    private enum CodingKeys: String, CodingKey {
        case minutes = "m"
        case effect = "e"
        case fallSigma = "s"
        case fallExponent = "p"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let minutes = try c.decode([Double].self, forKey: .minutes)
        let effect = try c.decode([Double].self, forKey: .effect)
        try self.init(
            points: zip(minutes, effect).map { Point(minutes: $0, effect: $1) },
            fallSigma: c.decode(Double.self, forKey: .fallSigma),
            fallExponent: c.decode(Double.self, forKey: .fallExponent),
        )
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(points.map(\.minutes), forKey: .minutes)
        try c.encode(points.map(\.effect), forKey: .effect)
        try c.encode(fallSigma, forKey: .fallSigma)
        try c.encode(fallExponent, forKey: .fallExponent)
    }
}
