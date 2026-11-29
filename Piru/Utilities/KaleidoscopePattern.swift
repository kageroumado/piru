import Foundation
import simd

/// The fold a seed word grows: the constant that shapes everything, how many
/// times it is applied, and the size of the cell its space repeats in.
///
/// A seed is read letter by letter, the way Reformer on ely.pink reads one, so
/// the same word grows the same fold here as there, and words that share
/// letters share structure.
nonisolated struct KaleidoscopePattern: Equatable, Sendable {
    /// The fold's constant.
    let fold: SIMD3<Double>
    /// How many times a sample is folded, 9 to 13: more draws finer points.
    let folds: Int
    /// Half the period of the folded space along each axis.
    let tile: Double
    /// The same word's hall: how many times smaller each cut is than the
    /// last, how far each is turned from the one before about two axes, in
    /// radians, and how fast the eye rolls as it flies, signed.
    let hallCut: Double
    let hallTurns: SIMD2<Double>
    let hallRoll: Double

    /// The seed the skin comes with.
    static let defaultSeed = "piru"
    /// What an empty seed is read as.
    private static let emptySeed = "yuna"
    private static let longestSeed = 64

    init(seed: String) {
        var letters = seed.lowercased().unicodeScalars.filter { !$0.properties.isWhitespace }.prefix(Self.longestSeed).map(Self.letter)
        if letters.isEmpty {
            letters = Self.emptySeed.unicodeScalars.map(Self.letter)
        }
        let count = letters.count
        let last = letters[count - 1]
        let base = 0.47 + Double(letters[0] % 24) / 24 * 0.23
        func off(_ letter: Int) -> Double {
            (Double(letter % 15) / 14 - 0.5) * 0.14
        }
        fold = SIMD3(base + off(letters[1 % count]), base + off(letters[2 % count]), base + off(last))
        folds = 9 + count % 5
        tile = 0.78 + Double(last % 18) / 17 * 0.17
        hallCut = [3, 3, 2.8, 3.2, 2.6, 3.4][letters[0] % 6]
        hallTurns = SIMD2([0, 0.7854, 0.5236, 0.2618, 0][letters[1 % count] % 5], [0, 0, 0.2618, 0.7854, 0.1309][last % 5])
        hallRoll = [0.012, -0.018, 0.026, -0.009][count % 4]
    }

    /// A letter's number: a to z are 0 to 25, the digits follow, and anything
    /// else falls somewhere among the thirty-six.
    private static func letter(_ scalar: Unicode.Scalar) -> Int {
        let code = Int(scalar.value)
        if code >= 97, code <= 122 { return code - 97 }
        if code >= 48, code <= 57 { return code - 22 }
        return code % 36
    }
}

/// Where the eye flies in a pattern's space.
///
/// A fold's space is lace in some places and solid in others. An eye that
/// flies through the solid parts sees one shape fill the screen, which is a
/// flood of color over the page. Where the lace is differs for every fold, so
/// it is looked for: the scene's own arithmetic is run here, coarsely, down a
/// few dozen candidate lines, and the line is kept on which the lit share of
/// the screen stays nearest a quarter and never fills it.
///
/// This is `Kaleidoscope.metal`'s sum, without its colors. The two must be
/// changed together.
nonisolated struct KaleidoscopeFlight: Equatable, Sendable, Codable {
    /// The line, straight down the third axis.
    var x: Double
    var y: Double
    /// How far along it the eye starts: the frame Reduce Motion holds.
    var start: Double
    /// How many times the scene's own exposure this fold is drawn at. Some
    /// folds are a few sparks in the dark at the exposure that suits others;
    /// those are turned up to ``sparseShare``.
    var gain = 1.0
    /// Which arithmetic the flight was planned for. A stored flight planned
    /// for another is looked for again.
    var arithmetic = KaleidoscopeFlight.arithmetic

    /// Raise this whenever the scene's sum changes what a flight finds, so
    /// the flights people's seeds have stored are planned again.
    static let arithmetic = 2

    /// The default seed's flight, as ``plan(for:lines:stations:)`` found it.
    /// Stored so the first launch does not wait on the search. If the scene's
    /// arithmetic changes, run the search again and store what it finds.
    static let piru = KaleidoscopeFlight(x: 0.5, y: 0.7, start: 0.6)

    // The scene's constants, as in the shader.
    private static let depths = 10
    private static let nearest: Float = 0.25
    private static let exposure: Float = 0.036
    private static let mostFromOneDepth: Float = 6
    private static let nearShare: Float = 0.02
    private static let nearDepths: Float = 10
    private static let haze: Float = 0.2
    private static let tooLarge: Float = 6
    private static let smallEnough: Float = 20
    private static let zoom: Float = 1.05

    /// The lit share aimed for, and the share above which a frame counts as
    /// flooded.
    static let wantedShare = 0.22
    static let floodShare = 0.45
    /// The lit share a sparse fold is turned up to, and the most it is turned
    /// up. Lower than ``wantedShare``: a fold that needs turning up is all
    /// fine dust, and that much dust at a quarter of the screen is a carpet.
    static let sparseShare = 0.12
    static let mostGain = 40.0
    private static let gainSteps = 9

    /// How finely the search looks: candidate lines across a quarter cell
    /// each way, and places along each line.
    static let searchLines = 4
    static let searchStations = 8
    private static let headings: [SIMD2<Float>] = [SIMD2(0.35, 0), SIMD2(0.05, -0.2), SIMD2(0.65, 0.2)]
    private static let raysAcross = 7
    private static let raysDown = 14

    /// The share of the screen that is lit, seen from `origin` at `heading`.
    static func litShare(pattern: KaleidoscopePattern, origin: SIMD3<Float>, heading: SIMD2<Float>, gain: Double = 1) -> Double {
        let gain = Float(gain)
        let c = SIMD3<Float>(pattern.fold)
        let tile = Float(pattern.tile)
        let stretch = 17 / Float(depths)
        let stride = 0.115 * stretch
        let dim = pow(0.78, stretch)
        let sy = sin(heading.y), cy = cos(heading.y), sx = sin(heading.x), cx = cos(heading.x)
        var lit = 0
        for row in 0 ..< raysDown {
            for column in 0 ..< raysAcross {
                // A phone's screen: twice as tall as it is wide, the long
                // side spanning -1 ... 1.
                let u = (Float(column) + 0.5) / Float(raysAcross) - 0.5
                let v = ((Float(row) + 0.5) / Float(raysDown) - 0.5) * 2
                var ray = simd_normalize(SIMD3<Float>(u * zoom, v * zoom, 1))
                ray = SIMD3(ray.x, cy * ray.y - sy * ray.z, sy * ray.y + cy * ray.z)
                ray = SIMD3(cx * ray.x - sx * ray.z, ray.y, sx * ray.x + cx * ray.z)

                var s = nearest
                var fade: Float = 1
                var sum: Float = 0
                for depth in 0 ..< depths {
                    var p = origin + ray * (s * 0.5)
                    p = simd_abs(SIMD3(repeating: tile) - (p - 2 * tile * (p / (2 * tile)).rounded(.down)))
                    var last: Float = 0
                    var change: Float = 0
                    var stretched: Float = 1
                    let seen = s * zoom / (smallEnough - tooLarge)
                    for _ in 0 ..< pattern.folds {
                        let inverse = 1 / max(simd_dot(p, p), 1e-5)
                        p = simd_abs(p) * inverse - c
                        let length = simd_length(p)
                        let next = min(max(stretched * inverse, 1e-12), 1e12)
                        let fine = min(max(min(stretched, next) * seen - tooLarge / (smallEnough - tooLarge), 0), 1)
                        stretched = next
                        change += fine * abs(length - last)
                        last = length
                    }
                    change = min(change, 400)
                    change *= change * change
                    let amount = max(change * 0.0016 * stretch * fade * (0.35 + s) * exposure * gain - haze, 0)
                    let ramp = simd_smoothstep(0, nearDepths, Float(depth))
                    let most = mostFromOneDepth * (nearShare + (1 - nearShare) * ramp)
                    sum += most * (1 - exp(-amount / most))
                    fade *= dim
                    s += stride
                }
                if sum > 0.5 { lit += 1 }
            }
        }
        return Double(lit) / Double(raysAcross * raysDown)
    }

    /// The lit share along a line, over every station and heading: its mean,
    /// its most, and the station whose share at rest is nearest the aim.
    private static func survey(pattern: KaleidoscopePattern, x: Double, y: Double, gain: Double, stations: Int) -> (mean: Double, most: Double, start: Double) {
        let tile = pattern.tile
        var total = 0.0
        var most = 0.0
        var start = 0.0
        var startMiss = Double.infinity
        for station in 0 ..< stations {
            let z = 2 * tile * Double(station) / Double(stations)
            let origin = SIMD3<Float>(Float(x), Float(y), Float(z))
            for (index, heading) in headings.enumerated() {
                let share = litShare(pattern: pattern, origin: origin, heading: heading, gain: gain)
                total += share
                most = max(most, share)
                if index == 0, abs(share - wantedShare) < startMiss {
                    startMiss = abs(share - wantedShare)
                    start = z
                }
            }
        }
        return (total / Double(stations * headings.count), most, start)
    }

    /// The best line through `pattern`'s space, the place on it to start, and
    /// the exposure it wants. A tenth of a second of arithmetic on a phone in
    /// a shipped build and several seconds in a debug one: call it off the
    /// main actor, and cancel it when its seed is replaced.
    static func plan(for pattern: KaleidoscopePattern, lines linesAcross: Int = searchLines, stations: Int = searchStations) -> KaleidoscopeFlight {
        let tile = pattern.tile
        var best = KaleidoscopeFlight(x: tile / 2, y: tile / 2, start: 0)
        var bestScore = Double.infinity
        var bestMean = 0.0
        // The space mirrors about `tile` on each axis, so a quarter of the
        // cell holds every line there is.
        for i in 0 ..< linesAcross {
            for j in 0 ..< linesAcross {
                // A newer seed has replaced this one: whatever is returned is
                // thrown away.
                if Task.isCancelled { return best }
                let x = tile * (Double(i) + 0.5) / Double(linesAcross)
                let y = tile * (Double(j) + 0.5) / Double(linesAcross)
                let found = survey(pattern: pattern, x: x, y: y, gain: 1, stations: stations)
                let score = max(0, found.most - floodShare) * 4 + abs(found.mean - wantedShare)
                if score < bestScore {
                    bestScore = score
                    bestMean = found.mean
                    best = KaleidoscopeFlight(x: x, y: y, start: found.start)
                }
            }
        }
        // A fold too sparse to light its share on any line is turned up on
        // the best one: the share only grows with the exposure, so the right
        // one is found by halving.
        guard bestMean < sparseShare else { return best }
        var low = 1.0, high = mostGain
        for _ in 0 ..< gainSteps {
            if Task.isCancelled { return best }
            let middle = (low * high).squareRoot()
            let found = survey(pattern: pattern, x: best.x, y: best.y, gain: middle, stations: stations)
            if found.mean < sparseShare, found.most < floodShare {
                low = middle
            } else {
                high = middle
            }
        }
        best.gain = low
        best.start = survey(pattern: pattern, x: best.x, y: best.y, gain: low, stations: stations).start
        return best
    }
}
