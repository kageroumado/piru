import SwiftUI

// Hanabi (花火): the night a whole valley lights its own fireworks. The
// picture is Medellín's Alborada, the midnight that opens December. There is
// no stage and no one show: a hillside of house lights climbing to a dark
// ridge, and from every barrio on it rockets, fountains, red flares and
// their smoke, all at once, with now and then a shell from the street below
// that opens over everything. Some barrio is always at it, and on the hour
// the whole valley answers together. By day (the invented one) it is the
// hour the night is named for, the alborada, first light: the lamps still
// on, the smoke lying in the valley, the last of the powder going up into a
// pale sky.

// MARK: - The night

/// How hard the valley is firing, from the clock alone.
nonisolated enum HanabiNight {
    /// The floor: some barrio is always at it.
    static let idle = 0.5
    /// How far the floor breathes above that, on a slow swell.
    static let swell = 0.14
    static let swellPeriod = 97.0
    /// An hour's strike builds for this long before the hour, holds for
    /// this long after it, and dies away over this long.
    static let build = 40.0
    static let hold = 100.0
    static let fall = 150.0
    /// Seconds between one shell from the street and the next, and how long
    /// one climbs before it opens.
    static let beat = 5.2
    static let climb = 1.2

    private static func ease(_ u: Double) -> Double {
        let c = max(0, min(1, u))
        return c * c * (3 - 2 * c)
    }

    /// Seconds into the hour, from the scene's clock: its minute, and the
    /// seconds the renderer's own time is into that minute.
    static func intoHour(clock: SceneClock, time: Double) -> Double {
        let minute = (clock.dayFraction * 1_440).rounded().truncatingRemainder(dividingBy: 60)
        let seconds = time.truncatingRemainder(dividingBy: 60)
        return minute * 60 + (seconds < 0 ? seconds + 60 : seconds)
    }

    /// The hour striking, 0 … 1, `second` seconds into the hour.
    static func strike(intoHour second: Double) -> Double {
        let wrapped = second.truncatingRemainder(dividingBy: 3_600)
        let into = wrapped < 0 ? wrapped + 3_600 : wrapped
        if into <= hold { return 1 }
        if into <= hold + fall { return 1 - ease((into - hold) / fall) }
        return ease(1 - (3_600 - into) / build)
    }

    /// The Alborada itself: the first two hours of the first of December,
    /// when the valley does not let up at all.
    static func isAlborada(_ clock: SceneClock) -> Bool {
        clock.month == 12 && clock.day == 1 && clock.dayFraction < 2.0 / 24
    }

    /// How roused the valley is, `idle` … 1.
    static func fervor(intoHour second: Double, time: Double, alborada: Bool = false) -> Double {
        guard !alborada else { return 1 }
        let floor = idle + swell * (0.5 + 0.5 * sin(time * 2 * .pi / swellPeriod))
        return floor + (1 - floor) * strike(intoHour: second)
    }

    /// How many shells go up from the street on one beat: one most beats,
    /// none on some, and two or three together once the valley is roused.
    static func shells(fervor: Double, roll: Double) -> Int {
        if fervor > 0.85 { return 3 }
        if fervor > 0.62 { return 2 }
        return roll < 0.4 + fervor * 0.7 ? 1 : 0
    }
}

// MARK: - The valley

/// The hillside, in its own unit square: `u` across the screen, `v` from the
/// ridge (0) down to the valley floor (1). Laid out once; a frame only places
/// it.
nonisolated enum HanabiValley {
    struct Lamp: Sendable {
        let u: Double
        let v: Double
        /// The ridge above it, worked out once: a frame places two thousand
        /// of these.
        let top: Double
        /// Radius in points on a 390 pt phone.
        let size: Double
        /// 0 sodium, 1 pale, 2 white.
        let kind: Int
        /// Which of the twinkling groups it belongs to.
        let phase: Int
    }

    /// A place fireworks go up from.
    struct Barrio: Sendable {
        let u: Double
        let v: Double
        /// Seconds from one salvo to its next, and where in that it starts.
        let period: Double
        let phase: Double
    }

    static let phases = 5
    /// Where the hillside meets the roofs in front of it, as a share of the
    /// screen's height.
    static let floor = 0.93

    /// The near ridge, as a share of the screen's height: high on the left,
    /// falling to the right.
    static func ridge(_ u: Double) -> Double {
        0.20 + 0.05 * u - 0.028 * sin(u * 3.1 + 0.4) - 0.010 * sin(u * 8.3 + 1.7) - 0.004 * sin(u * 21 + 0.3)
    }

    /// The mountain across the valley, which shows over the near ridge on
    /// the right.
    static func farRidge(_ u: Double) -> Double {
        0.235 - 0.075 * sin((u - 0.35) * 2.4) - 0.006 * sin(u * 13)
    }

    /// Ravines no one builds in, running down the hill: where each crosses
    /// the middle, how it leans, and how wide it is.
    private static let ravines: [(at: Double, lean: Double, width: Double)] = [
        (0.22, 0.10, 0.035), (0.53, -0.16, 0.028), (0.81, 0.07, 0.04),
    ]
    /// Wooded hills that stay dark.
    private static let woods: [(u: Double, v: Double, ru: Double, rv: Double)] = [
        (0.36, 0.30, 0.10, 0.07), (0.72, 0.62, 0.09, 0.06), (0.10, 0.70, 0.08, 0.06),
    ]

    /// How built-up the hill is at a point, 0 … 1.
    static func density(u: Double, v: Double) -> Double {
        // The houses stop short of the ridge, further up in some places
        // than in others.
        let edge = 0.025 + 0.085 * (0.5 + 0.5 * sin(u * 11.3 + 0.8)) * (0.5 + 0.5 * sin(u * 4.1 + 2.0)) + 0.02 * (0.5 + 0.5 * sin(u * 29))
        let climb = max(0, min(1, (v - edge) / 0.06))
        var d = climb * climb * (3 - 2 * climb)
        for ravine in ravines {
            let x = ravine.at + ravine.lean * (v - 0.5) + 0.02 * sin(v * 9 + ravine.at * 20)
            let g = abs(u - x) / ravine.width
            if g < 1 { d *= 0.10 + 0.90 * g * g }
        }
        for wood in woods {
            let q = pow((u - wood.u) / wood.ru, 2) + pow((v - wood.v) / wood.rv, 2)
            if q < 1 { d *= q * q }
        }
        // Densest across the middle of the slope.
        return d * (0.74 + 0.26 * (1 - min(1, abs(v - 0.5) * 1.9)))
    }

    /// Every lit window and street lamp on the hill. They sit in rows, as
    /// streets along a slope do, crowding toward the ridge where the hill is
    /// far away, and two avenues wind through them.
    static let lamps: [Lamp] = {
        var rng = SeededRNG(seed: 0xA1B0_2ADA)
        var lamps: [Lamp] = []
        func add(u: Double, v: Double, size: Double, kind: Int, phase: Int) {
            lamps.append(Lamp(u: u, v: v, top: ridge(u), size: size, kind: kind, phase: phase))
        }
        let rows = 84
        for row in 0 ..< rows {
            let t = (Double(row) + 0.5) / Double(rows)
            let v = pow(t, 1.25)
            for _ in 0 ..< Int(62 - 28 * t) {
                let u = rng.unit()
                let lane = v + (rng.unit() - 0.5) * 0.5 / Double(rows) + 0.010 * sin(u * 9 + Double(row) * 1.7)
                let roll = rng.unit(), kind = rng.unit(), size = rng.unit()
                let phase = Int(rng.next() % UInt64(phases))
                guard lane > 0, lane < 1, roll < density(u: u, v: lane) else { continue }
                let bright = kind > 0.95
                add(u: u, v: lane, size: (0.52 + 0.66 * lane) * (0.75 + 0.5 * size) * (bright ? 1.4 : 1), kind: bright ? 2 : kind > 0.64 ? 1 : 0, phase: phase)
            }
        }
        // The avenue down to the valley floor, and the road that winds up
        // the hill: lit end to end, as only a main road is.
        for step in 0 ..< 64 {
            let t = Double(step) / 63
            let off = (rng.unit() - 0.5) * 0.012, skip = rng.unit() < 0.14
            guard !skip else { continue }
            add(u: 0.97 - 0.62 * t + 0.045 * sin(t * 11), v: 0.55 + 0.43 * pow(t, 0.8) + off, size: 0.8 + 0.5 * t, kind: 1, phase: step % phases)
        }
        for step in 0 ..< 64 {
            let t = Double(step) / 63
            let off = (rng.unit() - 0.5) * 0.012, skip = rng.unit() < 0.14
            guard !skip else { continue }
            add(u: 0.14 + 0.46 * t + 0.07 * sin(t * 9.5) + off, v: 0.86 - 0.70 * t, size: 1.15 - 0.55 * t, kind: 0, phase: (step + 2) % phases)
        }
        return lamps
    }()

    /// The few lights on the mountain across the valley: `u`, and how far
    /// down from its ridge toward the near one, 0 … 1.
    static let farLamps: [(u: Double, drop: Double)] = {
        var rng = SeededRNG(seed: 0xFA211D)
        return (0 ..< 90).map { _ in
            let u = 0.40 + 0.60 * rng.unit()
            return (u, 0.25 + 0.75 * rng.unit().squareRoot())
        }
    }()

    /// Where the powder goes up from: only where people live.
    static let barrios: [Barrio] = {
        var rng = SeededRNG(seed: 0xBA22105)
        var barrios: [Barrio] = []
        while barrios.count < 46 {
            let u = 0.04 + 0.92 * rng.unit(), v = 0.10 + 0.80 * rng.unit()
            let period = 2.4 + 2.8 * rng.unit(), phase = rng.unit() * 40
            guard density(u: u, v: v) > 0.4 else { continue }
            barrios.append(Barrio(u: u, v: v, period: period, phase: phase))
        }
        return barrios
    }()
}

// MARK: - A frame's shared values

/// What everything in one frame shares.
private nonisolated struct HanabiStage {
    let fw: SkinFireworks
    let suits: [Color]
    let dark: Bool
    /// Points per point of a 390 pt phone, so a preview card holds the same
    /// picture small.
    let unit: Double
    /// How strongly light is drawn: full at a tab root, less on a page of copy.
    let strength: Double
    let intoHour: Double
    let alborada: Bool
    let fervor: Double

    /// How roused the valley was `ago` seconds before this frame, so a salvo
    /// keeps the mood it was lit in.
    func fervor(ago: Double, time: Double) -> Double {
        HanabiNight.fervor(intoHour: intoHour - ago, time: time - ago, alborada: alborada)
    }

    /// A suit's color in the sky. At first light a white or yellow star
    /// would be lost against it, so those two burn as the lamps do.
    func color(_ suit: Int) -> Color {
        guard !dark else { return suits[suit] }
        switch suit {
        case 1: return suits[1].mix(with: fw.lamp, by: 0.5)
        case 4: return fw.lamp
        default: return suits[suit]
        }
    }

    /// What a barrio's firework burns: any suit, gold, or violet, and red
    /// more often than the rest, as the Alborada's is.
    func pick(_ rng: inout SeededRNG) -> Color {
        switch Int(rng.next() % 9) {
        case 0, 1, 2: color(0)
        case 3: color(1)
        case 4: color(2)
        case 5: color(3)
        case 6: color(4)
        case 7: fw.lamp
        default: color(0).mix(with: color(3), by: 0.5)
        }
    }
}

/// One barrio's firework, `age` seconds after it was lit.
private nonisolated struct HanabiSalvo {
    let at: CGPoint
    /// Nearer the valley floor, bigger.
    let scale: Double
    let age: Double
    /// Seconds it has before the barrio's next.
    let span: Double
    let fervor: Double
    var rng: SeededRNG
}

/// One sphere of stars `b` (0 … 1) through its life.
private nonisolated struct HanabiBurst {
    let centre: CGPoint
    let reach: Double
    let b: Double
    /// Points per point of the shell as drawn at full size.
    let scale: Double
    var stars: Int
    /// How much of its travel a star's streak covers.
    var tail: Double
    var width: Double
    /// Points a star has fallen by the end.
    var sag: Double
    var color: Color
    /// A point of this color at the tip of every `headEvery`th star.
    var heads: Color?
    var headEvery = 3
    var headSize = 1.5
    /// Strands that end in glitter, late.
    var glitter = false
    var opening = 2.6
    var fading = 2.0
}

private nonisolated enum HanabiShell: CaseIterable {
    /// Fine long streaks with gold points among them.
    case chrysanthemum
    /// The gold one whose strands hang and fall.
    case willow
    /// A round ball of short stars about a pistil of another color.
    case peony
    /// Two colors, star by star.
    case dahlia

    var life: Double {
        switch self {
        case .willow: 4.4
        case .chrysanthemum: 3.4
        case .dahlia: 3.2
        case .peony: 3.0
        }
    }
}

// MARK: - The scene

nonisolated extension SceneRenderer {
    func drawFireworks(_ fw: SkinFireworks, in context: inout GraphicsContext) {
        guard size.width > 0, size.height > 0 else { return }
        let intoHour = HanabiNight.intoHour(clock: clock, time: time)
        let alborada = HanabiNight.isAlborada(clock)
        let stage = HanabiStage(
            fw: fw,
            suits: fw.suits.count >= 5 ? fw.suits : [Color](repeating: fw.spark, count: 5),
            dark: dark,
            unit: max(0.3, min(1.25, Double(size.width) / 390)),
            // Light on a page of copy steps back half as far as a figure does.
            strength: (1 + figureStrength) / 2,
            intoHour: intoHour,
            alborada: alborada,
            // First light finds the valley tired.
            fervor: HanabiNight.fervor(intoHour: intoHour, time: time, alborada: alborada) * (dark ? 1 : 0.6),
        )
        drawValleySky(stage, in: &context)
        drawHillside(stage, in: &context)
        drawLamps(stage, in: &context)
        drawValleyHaze(stage, in: &context)
        drawBarrios(stage, in: &context)
        drawShells(stage, in: &context)
        drawRooftops(stage, in: &context)
    }

    private func spot(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    private func between(_ a: CGPoint, _ b: CGPoint, _ u: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
    }

    private func dot(_ p: CGPoint, _ r: Double) -> CGRect {
        CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    }

    /// A point of the hillside on screen.
    private func slope(_ u: Double, _ v: Double) -> CGPoint {
        let top = HanabiValley.ridge(u)
        let shift = parallax(0.12 + 0.3 * v)
        return CGPoint(x: u * size.width + shift.width, y: (top + v * (HanabiValley.floor - top)) * size.height + shift.height)
    }

    /// A silhouette from `line` (a share of the height, per share of the
    /// width) down to the bottom of the screen.
    private func outline(_ line: (Double) -> Double, depth: Double) -> Path {
        let w = Double(size.width), h = Double(size.height)
        let shift = parallax(depth)
        var path = Path()
        path.move(to: spot(-12, h + 12))
        var x = -12.0
        while x <= w + 12 {
            path.addLine(to: spot(x, line((x - shift.width) / w) * h + shift.height))
            x += 6
        }
        path.addLine(to: spot(w + 12, h + 12))
        path.closeSubpath()
        return path
    }

    // MARK: Sky and hill

    private func drawValleySky(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let fw = stage.fw
        let w = Double(size.width), h = Double(size.height)
        // The city's own glow on its smoke, deepest at the ridge. At first
        // light it is the dawn coming up behind the mountain.
        let glow = stage.dark ? fw.lamp.mix(with: fw.haze, by: 0.4) : fw.lamp
        let most = stage.dark ? 0.07 + 0.10 * stage.fervor : 0.15
        context.fill(
            Path(CGRect(x: 0, y: 0, width: w, height: h * 0.30)),
            with: .linearGradient(Gradient(colors: [glow.opacity(0), glow.opacity(most)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.30)),
        )
        if stage.dark {
            var rng = SeededRNG(seed: 0x8A0B)
            var stars = Path()
            for _ in 0 ..< 22 {
                let p = spot(rng.unit() * w + parallax(0.05).width, rng.unit() * h * 0.17)
                stars.addEllipse(in: dot(p, 0.5 + rng.unit() * 0.5))
            }
            context.fill(stars, with: .color(fw.star.opacity(0.22)))
        } else {
            bloom(fw.lamp, at: spot(w * 0.84, h * HanabiValley.farRidge(0.84)), radius: w * 0.6, alpha: 0.16, in: &context)
        }
    }

    private func drawHillside(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let fw = stage.fw
        let w = Double(size.width), h = Double(size.height)
        // The mountain across the valley, hazier for the distance.
        let far = outline(HanabiValley.farRidge, depth: 0.06)
        context.fill(far, with: .color(stage.dark ? fw.hill.mix(with: fw.haze, by: 0.07) : fw.hill.opacity(0.34)))
        var lights = Path()
        for lamp in HanabiValley.farLamps {
            let top = HanabiValley.farRidge(lamp.u), near = HanabiValley.ridge(lamp.u)
            guard near - top > 0.012 else { continue }
            let p = spot(lamp.u * w + parallax(0.06).width, (top + (near - top) * lamp.drop) * h)
            lights.addEllipse(in: dot(p, 0.42 * stage.unit))
        }
        context.fill(lights, with: .color(fw.lamp.opacity((stage.dark ? 0.6 : 0.35) * stage.strength)))
        let near = outline(HanabiValley.ridge, depth: 0.12)
        guard !stage.dark else {
            context.fill(near, with: .color(fw.hill))
            return
        }
        // At first light the hill is its spurs, one behind another, each
        // standing out of the mist that lies at its own foot.
        func misted(_ path: Path, from top: Double, strength: Double) {
            context.fill(path, with: .linearGradient(
                Gradient(colors: [fw.hill.opacity(strength), fw.hill.opacity(strength * 0.18)]),
                startPoint: CGPoint(x: 0, y: h * top), endPoint: CGPoint(x: 0, y: h * (top + 0.27)),
            ))
        }
        misted(near, from: 0.19, strength: 0.56)
        misted(outline({ 0.47 + 0.05 * sin($0 * 2.6 + 1.0) + 0.012 * sin($0 * 9 + 2) }, depth: 0.2), from: 0.43, strength: 0.5)
        misted(outline({ 0.69 - 0.045 * sin($0 * 2.1 - 0.4) + 0.010 * sin($0 * 11) }, depth: 0.3), from: 0.65, strength: 0.52)
    }

    /// The lamps, in a handful of groups that twinkle out of step: a far
    /// city's lights never hold still.
    private func drawLamps(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let fw = stage.fw
        let w = Double(size.width), h = Double(size.height)
        let phases = HanabiValley.phases
        var groups = [Path](repeating: Path(), count: 3 * phases)
        for (index, lamp) in HanabiValley.lamps.enumerated() {
            // By first light most of them are off.
            if !stage.dark, index % 6 != 0 { continue }
            let shift = parallax(0.12 + 0.3 * lamp.v)
            let p = spot(lamp.u * w + shift.width, (lamp.top + lamp.v * (HanabiValley.floor - lamp.top)) * h + shift.height)
            let r = lamp.size * stage.unit
            // The far ones are under a pixel: a square costs less than a
            // circle no one can tell it from.
            if r < 0.8 {
                groups[lamp.kind * phases + lamp.phase].addRect(dot(p, r * 0.9))
            } else {
                groups[lamp.kind * phases + lamp.phase].addEllipse(in: dot(p, r))
            }
        }
        let pale = fw.lamp.mix(with: fw.spark, by: stage.dark ? 0.42 : 0.2)
        let colors = stage.dark ? [fw.lamp, pale, fw.spark] : [pale, pale, pale]
        for kind in 0 ..< 3 {
            for phase in 0 ..< phases {
                let twinkle = 0.7 + 0.3 * sin(time * (0.6 + 0.27 * Double(phase)) + Double(phase) * 1.9 + Double(kind))
                let alpha = (stage.dark ? [0.92, 0.92, 1.0][kind] : 0.6) * twinkle * stage.strength
                context.fill(groups[kind * phases + phase], with: .color(colors[kind].opacity(alpha)))
            }
        }
    }

    /// The powder's smoke, lying across the hill in long banks and drifting.
    /// The harder the valley fires, the more of it.
    private func drawValleyHaze(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let w = Double(size.width), h = Double(size.height)
        let tint = stage.dark ? stage.fw.haze.mix(with: stage.fw.lamp, by: 0.3) : stage.fw.haze
        var rng = SeededRNG(seed: 0x4A2E)
        for bank in 0 ..< 6 {
            let speed = (0.003 + rng.unit() * 0.004) * (bank % 2 == 0 ? 1 : -1)
            let travel = (rng.unit() + time * speed).truncatingRemainder(dividingBy: 1.6)
            let x = ((travel < 0 ? travel + 1.6 : travel) - 0.3) * w
            let y = h * (0.32 + rng.unit() * 0.5)
            let reach = w * (0.42 + rng.unit() * 0.3)
            let flat = 0.2 + rng.unit() * 0.14
            let alpha = stage.dark ? 0.02 + 0.07 * stage.fervor : 0.3
            var layer = context
            layer.translateBy(x: x, y: y)
            layer.scaleBy(x: 1, y: flat)
            bloom(tint, at: .zero, radius: reach, alpha: alpha, in: &layer)
        }
    }

    // MARK: The barrios

    private func drawBarrios(_ stage: HanabiStage, in context: inout GraphicsContext) {
        if stage.dark { context.blendMode = .plusLighter }
        defer { context.blendMode = .normal }
        for (index, barrio) in HanabiValley.barrios.enumerated() {
            let at = slope(barrio.u, barrio.v)
            let scale = (0.55 + 0.8 * barrio.v) * stage.unit
            // A second voice joins the first once the valley is roused.
            for voice in 0 ..< 2 {
                let local = time + barrio.phase + Double(voice) * barrio.period * 0.47
                let number = (local / barrio.period).rounded(.down)
                let age = local - number * barrio.period
                var rng = SeededRNG(seed: UInt64(bitPattern: Int64(number)) &* 0x9E37_79B9 &+ UInt64(index * 2 + voice) &* 0x85EB_CA6B &+ 11)
                let fervor = stage.fervor(ago: age, time: time) * (stage.dark ? 1 : 0.6)
                let chance = voice == 0 ? 0.4 + 0.6 * fervor : (fervor - 0.6) * 2.2
                let roll = rng.unit(), wait = rng.unit() * barrio.period * 0.25
                guard roll < chance, age >= wait else { continue }
                var salvo = HanabiSalvo(at: at, scale: scale, age: age - wait, span: barrio.period - wait, fervor: fervor, rng: rng)
                drawSalvo(&salvo, stage, in: &context)
            }
        }
    }

    /// What a barrio sends up: mostly shells that pop over the roofs, then
    /// rockets, fountains, strings of crackers, and the red flares whose
    /// smoke is the color of the night, more of those the more roused it is.
    private func drawSalvo(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let pick = salvo.rng.unit()
        let flares = 0.03 + 0.12 * salvo.fervor
        // A spray of sparks is nothing against a pale sky: by day it is
        // smoke, threads and shells.
        guard stage.dark || pick < flares || pick >= flares + 0.24 else {
            drawPop(&salvo, stage, in: &context)
            return
        }
        if pick < flares {
            drawFlare(&salvo, stage, in: &context)
        } else if pick < flares + 0.13 {
            drawFountain(&salvo, stage, in: &context)
        } else if pick < flares + 0.24 {
            drawCrackers(&salvo, stage, in: &context)
        } else if pick < flares + 0.42 {
            drawRocket(&salvo, stage, in: &context)
        } else {
            drawPop(&salvo, stage, in: &context)
        }
    }

    /// A shell over the roofs: up on a spark, open, gone in a second or
    /// two. One in three is a size up from the rest.
    private func drawPop(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let s = salvo.scale
        let color = stage.pick(&salvo.rng)
        let size = salvo.rng.unit()
        let large = size < 0.32 || !stage.dark
        let apex = spot(salvo.at.x + (salvo.rng.unit() - 0.5) * 16 * s, salvo.at.y - (large ? 34 + salvo.rng.unit() * 30 : 14 + salvo.rng.unit() * 24) * s)
        let reach = (large ? 17 + salvo.rng.unit() * 14 : 7 + salvo.rng.unit() * 9) * s
        let life = (large ? 1.7 : 1.1) + salvo.rng.unit() * 0.6
        let fine = salvo.rng.unit() < 0.5
        let rise = large ? 0.6 : 0.4
        if salvo.age < rise {
            let u = salvo.age / rise
            var tail = Path()
            tail.move(to: between(salvo.at, apex, max(0, u - 0.4)))
            tail.addLine(to: between(salvo.at, apex, u))
            context.stroke(tail, with: .color((stage.dark ? stage.fw.lamp : stage.fw.smoke).opacity(0.6 * stage.strength)), style: StrokeStyle(lineWidth: max(0.7, 0.9 * s), lineCap: .round))
            return
        }
        let b = (salvo.age - rise) / life
        guard b < 1 else { return }
        let open = 1 - pow(1 - b, 2.6), fade = pow(1 - b, 1.7)
        if stage.dark {
            if b < 0.14 { bloom(stage.fw.spark, at: apex, radius: reach * 0.8, alpha: 0.6 * (1 - b / 0.14) * stage.strength, in: &context) }
            bloom(color, at: apex, radius: reach * 1.8, alpha: 0.26 * fade * stage.strength, in: &context)
        } else {
            bloom(stage.fw.smoke, at: spot(apex.x + 5 * s * b, apex.y), radius: reach * (0.6 + 0.7 * open), alpha: 0.2 * sin(.pi * b) * stage.strength, in: &context)
        }
        var burst = HanabiBurst(centre: apex, reach: reach, b: b, scale: s, stars: large ? 40 : 20, tail: fine ? 0.55 : 0.3, width: max(0.8 / s, fine ? 0.95 : 1.25), sag: 12, color: color)
        burst.fading = 1.7
        drawBurst(burst, stage, rng: &salvo.rng, in: &context)
    }

    /// A volador: a long climb on a gold tail, a white flash at the top.
    private func drawRocket(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let s = salvo.scale, fw = stage.fw
        let climb = 0.8 + salvo.rng.unit() * 0.6
        let height = (50 + salvo.rng.unit() * 70) * s
        let lean = (salvo.rng.unit() - 0.5) * 0.5
        let color = stage.pick(&salvo.rng)
        let spin = salvo.rng.unit()
        let top = spot(salvo.at.x + sin(lean) * height, salvo.at.y - cos(lean) * height)
        if salvo.age < climb {
            let u = salvo.age / climb
            let eased = 1 - pow(1 - u, 1.8)
            let head = between(salvo.at, top, eased)
            var tail = Path()
            if stage.dark {
                let from = between(salvo.at, top, max(0, eased - 0.24))
                tail.move(to: from)
                tail.addLine(to: head)
                context.stroke(tail, with: .linearGradient(Gradient(colors: [fw.lamp.opacity(0), fw.lamp.opacity(0.85 * stage.strength)]), startPoint: from, endPoint: head), style: StrokeStyle(lineWidth: max(0.8, 1.1 * s), lineCap: .round))
                context.fill(Path(ellipseIn: dot(head, max(0.7, 0.9 * s))), with: .color(fw.spark.opacity(0.95 * stage.strength)))
            } else {
                // By day a rocket is the thread of smoke it leaves.
                tail.move(to: salvo.at)
                tail.addLine(to: head)
                context.stroke(tail, with: .color(fw.smoke.opacity(0.4 * (1 - u * 0.5) * stage.strength)), style: StrokeStyle(lineWidth: max(0.7, 0.9 * s), lineCap: .round))
            }
            return
        }
        let b = (salvo.age - climb) / 0.6
        guard b < 1 else { return }
        if stage.dark {
            bloom(fw.spark, at: top, radius: 10 * s * (0.6 + b), alpha: 0.7 * (1 - b) * stage.strength, in: &context)
        } else {
            bloom(fw.smoke, at: top, radius: 8 * s * (0.5 + b), alpha: 0.28 * (1 - b) * stage.strength, in: &context)
        }
        var star = Path()
        let dist = 11 * s * (1 - pow(1 - b, 2))
        for k in 0 ..< 9 {
            let turn = (Double(k) + spin) / 9 * 2 * .pi
            star.move(to: spot(top.x + cos(turn) * dist * 0.45, top.y + sin(turn) * dist * 0.45))
            star.addLine(to: spot(top.x + cos(turn) * dist, top.y + sin(turn) * dist))
        }
        context.stroke(star, with: .color(color.opacity((1 - b) * stage.strength)), style: StrokeStyle(lineWidth: max(0.8, 1.0 * s), lineCap: .round))
    }

    /// A volcán: a fan of gold sparks from the ground for a few seconds.
    private func drawFountain(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let s = salvo.scale, fw = stage.fw
        let life = min(salvo.span, 2.4 + salvo.rng.unit() * 1.8)
        let height = (12 + salvo.rng.unit() * 12) * s
        guard salvo.age < life else { return }
        let env = min(1, salvo.age / 0.25) * min(1, (life - salvo.age) / 0.5)
        let gold = stage.dark ? fw.lamp.mix(with: fw.spark, by: 0.35) : fw.lamp
        let foot = salvo.at
        var spray = Path(), ends = Path()
        for k in 0 ..< 26 {
            // Most go nearly straight up; a few are thrown wide.
            let throwing = salvo.rng.unit() - 0.5
            let lean = throwing * abs(throwing) * 3.4
            let far = 0.55 + salvo.rng.unit() * 0.45
            let cycle = salvo.age * (1.2 + salvo.rng.unit() * 0.9) + Double(k) / 26
            let q = cycle - cycle.rounded(.down)
            func along(_ q: Double) -> CGPoint {
                CGPoint(x: foot.x + sin(lean) * height * far * q, y: foot.y - height * far * (2.2 * q - 1.35 * q * q))
            }
            spray.move(to: along(max(0, q - 0.09)))
            spray.addLine(to: along(q))
            if k % 3 == 0, q > 0.5 { ends.addEllipse(in: dot(along(q), max(0.5, 0.65 * s))) }
        }
        context.stroke(spray, with: .color(gold.opacity(0.85 * env * stage.strength)), style: StrokeStyle(lineWidth: max(0.6, 0.75 * s), lineCap: .round))
        context.fill(ends, with: .color((stage.dark ? fw.spark : gold).opacity(env * stage.strength)))
        if stage.dark {
            bloom(gold, at: spot(foot.x, foot.y - height * 0.3), radius: height * 0.9, alpha: 0.4 * env * stage.strength, in: &context)
        }
    }

    /// A string of crackers: nothing rises, a patch of the hill glitters.
    private func drawCrackers(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let s = salvo.scale, fw = stage.fw
        let life = min(salvo.span, 1.4 + salvo.rng.unit() * 1.2)
        let spread = (10 + salvo.rng.unit() * 10) * s
        guard salvo.age < life else { return }
        let env = min(1, salvo.age / 0.15) * min(1, (life - salvo.age) / 0.4)
        let centre = spot(salvo.at.x, salvo.at.y - spread * 0.4)
        var glitter = Path()
        for k in 0 ..< 22 {
            let turn = salvo.rng.unit() * 2 * .pi, far = salvo.rng.unit().squareRoot()
            guard sin(time * 31 + Double(k) * 2.7 + salvo.at.x) > 0.3 else { continue }
            glitter.addEllipse(in: dot(spot(centre.x + cos(turn) * spread * far, centre.y + sin(turn) * spread * far * 0.7), max(0.55, 0.75 * s)))
        }
        context.fill(glitter, with: .color((stage.dark ? fw.spark : fw.lamp).opacity(env * stage.strength)))
        if stage.dark {
            bloom(fw.spark, at: centre, radius: spread * 1.4, alpha: 0.10 * env * stage.strength, in: &context)
        }
    }

    /// A bengala: a red flare burning for seconds inside the cloud of its
    /// own smoke, which it lights and which drifts off down the street.
    private func drawFlare(_ salvo: inout HanabiSalvo, _ stage: HanabiStage, in context: inout GraphicsContext) {
        let s = salvo.scale, fw = stage.fw
        let life = min(salvo.span, 4.5 + salvo.rng.unit() * 2.5)
        let color = salvo.rng.unit() < 0.82 ? stage.color(0) : stage.color(2)
        let radius = (22 + salvo.rng.unit() * 16) * s
        let wind = (salvo.rng.unit() < 0.5 ? -1.0 : 1.0) * (10 + salvo.rng.unit() * 14) * s
        guard salvo.age < life else { return }
        let env = min(1, salvo.age / 0.8) * min(1, (life - salvo.age) / 1.4)
        let grown = salvo.age / life
        // The cloud: lobes of smoke, each further downwind and higher than
        // the last, so it is never a disc.
        for lobe in 0 ..< 5 {
            let along = Double(lobe) / 4
            let jitter = salvo.rng.unit() - 0.5
            let centre = spot(
                salvo.at.x + wind * along * (0.5 + 1.4 * grown) + jitter * radius * 0.5,
                salvo.at.y - radius * (0.15 + 0.55 * along) * (0.6 + 0.6 * grown),
            )
            let reach = radius * (0.75 + 0.5 * along) * (0.7 + 0.5 * grown)
            let pulse = 0.85 + 0.15 * sin(time * (5 + Double(lobe)) + salvo.at.x + Double(lobe) * 1.7)
            if stage.dark {
                bloom(color, at: centre, radius: reach, alpha: (0.30 - 0.19 * along) * env * pulse * stage.strength, in: &context)
            } else {
                // By day a flare is its smoke, and the smoke is its color.
                bloom(color.mix(with: fw.haze, by: 0.3), at: centre, radius: reach, alpha: (0.20 - 0.10 * along) * env * stage.strength, in: &context)
            }
        }
        if stage.dark {
            bloom(fw.spark.mix(with: color, by: 0.3), at: salvo.at, radius: 4.5 * s, alpha: 0.95 * env * stage.strength, in: &context)
        }
        // And the sparks it spits, all through the cloud.
        var sparks = Path()
        for k in 0 ..< 18 {
            let x = (salvo.rng.unit() - 0.5) * 2, y = salvo.rng.unit()
            guard sin(time * 19 + Double(k) * 3.1 + salvo.at.y) > 0.2 else { continue }
            sparks.addEllipse(in: dot(spot(salvo.at.x + x * radius * 0.9 + wind * y * grown, salvo.at.y - y * radius * 0.9), max(0.5, 0.7 * s)))
        }
        context.fill(sparks, with: .color((stage.dark ? color.mix(with: fw.spark, by: 0.35) : color).opacity(0.9 * env * stage.strength)))
    }

    // MARK: Shells from the street

    /// The big ones, from just below where you stand: they climb past the
    /// whole hillside and open over the ridge.
    private func drawShells(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let slot = (time / HanabiNight.beat).rounded(.down)
        // A shell outlives its beat, so the one before is still in the air.
        for back in 0 ... 1 {
            let number = slot - Double(back)
            let age = time - number * HanabiNight.beat
            var rng = SeededRNG(seed: UInt64(bitPattern: Int64(number)) &* 0xC2B2_AE35 &+ 5)
            let fervor = stage.fervor(ago: age, time: time) * (stage.dark ? 1 : 0.6)
            let count = HanabiNight.shells(fervor: fervor, roll: rng.unit())
            for k in 0 ..< count {
                let wait = Double(k) * (0.45 + rng.unit() * 0.6)
                var deal = SeededRNG(seed: rng.next())
                drawShell(age: age - wait, stage, rng: &deal, in: &context)
            }
        }
    }

    private func drawShell(age: Double, _ stage: HanabiStage, rng: inout SeededRNG, in context: inout GraphicsContext) {
        let fw = stage.fw, unit = stage.unit
        let w = Double(size.width), h = Double(size.height)
        let x = w * (0.14 + 0.72 * rng.unit())
        let apex = spot(x + parallax(0.5).width, h * (0.095 + 0.20 * rng.unit()))
        let reach = (74 + 62 * rng.unit()) * unit
        let style = HanabiShell.allCases[Int(rng.next() % UInt64(HanabiShell.allCases.count))]
        let color = stage.pick(&rng), second = stage.pick(&rng)
        let from = spot(x + (rng.unit() - 0.5) * 60 * unit, h * 0.97)
        guard age >= 0 else { return }

        if age < HanabiNight.climb {
            // The climb: a spark on a thinning tail, slowing as it tops out.
            let u = age / HanabiNight.climb
            let eased = 1 - pow(1 - u, 2.2)
            let head = between(from, apex, eased), back = between(from, apex, max(0, eased - 0.14))
            var tail = Path()
            tail.move(to: back)
            tail.addLine(to: head)
            if stage.dark {
                context.blendMode = .plusLighter
                context.stroke(tail, with: .linearGradient(Gradient(colors: [fw.lamp.opacity(0), fw.lamp.opacity(0.8 * stage.strength)]), startPoint: back, endPoint: head), style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round))
                context.fill(Path(ellipseIn: dot(head, 1.8 * unit)), with: .color(fw.spark.opacity(0.95 * stage.strength)))
                context.blendMode = .normal
            } else {
                context.stroke(tail, with: .color(fw.smoke.opacity(0.4 * stage.strength)), style: StrokeStyle(lineWidth: 1.3 * unit, lineCap: .round))
            }
            return
        }

        let b = (age - HanabiNight.climb) / style.life
        guard b < 1 else { return }
        let open = 1 - pow(1 - b, 2.6), fade = pow(1 - b, 2.0)
        // Its own smoke, left hanging where it opened and carried off.
        bloom(fw.smoke, at: spot(apex.x + 24 * unit * b, apex.y + 8 * unit * b), radius: reach * (0.45 + 0.5 * open), alpha: (stage.dark ? 0.07 : 0.17) * sin(.pi * min(1, b * 1.1)) * stage.strength, in: &context)
        if stage.dark {
            context.blendMode = .plusLighter
            // The break, white for an instant; the shell's light inside its
            // smoke; and the whole valley lit by it.
            if b < 0.07 { bloom(fw.spark, at: apex, radius: reach * (0.15 + 4 * b), alpha: 0.45 * (1 - b / 0.07) * stage.strength, in: &context) }
            bloom(color, at: apex, radius: reach * (0.5 + 0.7 * open), alpha: 0.15 * fade * stage.strength, in: &context)
            bloom(color, at: spot(apex.x, h * 0.34), radius: reach * 3.0, alpha: 0.05 * fade * stage.strength, in: &context)
        }
        defer { context.blendMode = .normal }

        let gold = stage.dark ? fw.lamp.mix(with: fw.spark, by: 0.2) : fw.lamp
        var burst = HanabiBurst(centre: apex, reach: reach, b: b, scale: unit, stars: 130, tail: 0.5, width: 1.05, sag: 30, color: color)
        switch style {
        case .chrysanthemum:
            burst.heads = gold
        case .willow:
            burst.stars = 96
            burst.tail = 0.74
            burst.width = 1.25
            burst.sag = 150
            burst.color = gold
            burst.glitter = true
            burst.opening = 1.9
            burst.fading = 1.25
        case .peony:
            burst.stars = 92
            burst.tail = 0.3
            burst.width = 1.6
            burst.sag = 26
            burst.heads = color
            burst.headEvery = 1
            burst.headSize = 1.35
        case .dahlia:
            burst.stars = 56
            burst.tail = 0.4
            burst.width = 1.5
        }
        drawBurst(burst, stage, rng: &rng, in: &context)
        switch style {
        case .peony:
            // The pistil: a second, smaller sphere in another color.
            let pistil = HanabiBurst(centre: apex, reach: reach * 0.42, b: b, scale: unit, stars: 36, tail: 0.4, width: 1.3, sag: 26, color: second)
            drawBurst(pistil, stage, rng: &rng, in: &context)
        case .dahlia:
            burst.color = second
            drawBurst(burst, stage, rng: &rng, in: &context)
        case .chrysanthemum, .willow:
            break
        }
    }

    /// One sphere of stars. Each is a streak back the way it came, brighter
    /// at the tip: stars drawn as dots read as a dotted circle, never as a
    /// shell. They are spread over a sphere, so seen from the side they fill
    /// the disc and crowd at its rim.
    private func drawBurst(_ burst: HanabiBurst, _ stage: HanabiStage, rng: inout SeededRNG, in context: inout GraphicsContext) {
        let scale = burst.scale, b = burst.b
        let open = 1 - pow(1 - b, burst.opening)
        let fade = pow(1 - b, burst.fading)
        let alpha = min(1, fade * 1.2) * stage.strength * (stage.dark ? 1 : 0.85)
        var tails = Path(), middles = Path(), tips = Path(), heads = Path(), glitter = Path()
        for n in 0 ..< burst.stars {
            let lot = rng.unit(), turn = rng.unit() * 2 * .pi, speed = 0.86 + rng.unit() * 0.14
            let z = lot * 2 - 1
            let rho = (1 - z * z).squareRoot()
            let dx = cos(turn) * rho, dy = sin(turn) * rho
            let dist = burst.reach * open * speed
            let sag = burst.sag * scale * b * b * (0.6 + 0.4 * speed)
            let tip = spot(burst.centre.x + dx * dist, burst.centre.y + dy * dist + sag)
            let start = 1 - burst.tail
            let from = spot(burst.centre.x + dx * dist * start, burst.centre.y + dy * dist * start + sag * 0.5)
            // Three lengths of it, each brighter than the last: a fade
            // toward the tail without a gradient per star.
            let third = between(from, tip, 0.4), last = between(from, tip, 0.72)
            tails.move(to: from)
            tails.addLine(to: third)
            middles.move(to: third)
            middles.addLine(to: last)
            tips.move(to: last)
            tips.addLine(to: tip)
            if burst.heads != nil, n % burst.headEvery == 0 {
                heads.addEllipse(in: dot(tip, burst.headSize * scale * (1 - b * 0.4)))
            }
            if burst.glitter, b > 0.35, sin(time * 23 + Double(n) * 2.4) > 0.5 {
                glitter.addEllipse(in: dot(tip, 1.25 * scale))
            }
        }
        let line = StrokeStyle(lineWidth: burst.width * scale, lineCap: .butt)
        context.stroke(tails, with: .color(burst.color.opacity(alpha * 0.16)), style: line)
        context.stroke(middles, with: .color(burst.color.opacity(alpha * 0.48)), style: line)
        context.stroke(tips, with: .color(burst.color.opacity(alpha)), style: StrokeStyle(lineWidth: burst.width * scale, lineCap: .round))
        if let color = burst.heads {
            context.fill(heads, with: .color(color.opacity(alpha)))
        }
        if burst.glitter {
            context.fill(glitter, with: .color(stage.fw.spark.opacity(alpha)))
        }
    }

    // MARK: Where you stand

    /// The roofs just below: a tower, a few houses, a pole and its wires,
    /// and the string of December lights someone has hung along a roof.
    private func drawRooftops(_ stage: HanabiStage, in context: inout GraphicsContext) {
        let fw = stage.fw, unit = stage.unit
        let w = Double(size.width), h = Double(size.height)
        let shift = Double(parallax(0.9).width)
        // The valley floor's glow, so the roofs stand against something.
        let glow = stage.dark ? 0.10 + 0.06 * stage.fervor : 0.10
        context.fill(
            Path(CGRect(x: 0, y: h * 0.70, width: w, height: h * 0.30)),
            with: .linearGradient(Gradient(colors: [fw.lamp.opacity(0), fw.lamp.opacity(glow)]), startPoint: CGPoint(x: 0, y: h * 0.70), endPoint: CGPoint(x: 0, y: h * 0.96)),
        )
        var roofs = Path(), lit = Path(), dim = Path()
        var rng = SeededRNG(seed: 0x700F5)
        func block(x: Double, width: Double, top: Double, columns: Int) {
            roofs.addRect(CGRect(x: x, y: top, width: width, height: h - top + 12))
            let cell = width / Double(columns)
            var y = top + 7 * unit
            while y < h - 4 * unit {
                for column in 0 ..< columns {
                    let wide = cell * (0.3 + rng.unit() * 0.22)
                    let pane = CGRect(x: x + cell * (Double(column) + 0.22), y: y, width: wide, height: 3.8 * unit)
                    let roll = rng.unit()
                    if roll < 0.2 { lit.addRect(pane) } else if roll < 0.36 { dim.addRect(pane) }
                }
                y += 10 * unit
            }
        }
        // Houses along the bottom, some gabled, some with a water tank.
        var x = -14.0 + shift
        while x < w + 14 {
            let width = (30 + rng.unit() * 24) * unit
            let top = h - (30 + rng.unit() * 26) * unit
            roofs.addRect(CGRect(x: x, y: top, width: width, height: h - top + 12))
            let kind = rng.unit()
            if kind < 0.4 {
                roofs.move(to: spot(x - 2 * unit, top))
                roofs.addLine(to: spot(x + width / 2, top - 9 * unit))
                roofs.addLine(to: spot(x + width + 2 * unit, top))
                roofs.closeSubpath()
            } else if kind < 0.62 {
                roofs.addRect(CGRect(x: x + width * 0.55, y: top - 9 * unit, width: 8 * unit, height: 6 * unit))
                roofs.addRect(CGRect(x: x + width * 0.55 + 1.2 * unit, y: top - 3 * unit, width: 1.2 * unit, height: 3 * unit))
                roofs.addRect(CGRect(x: x + width * 0.55 + 5.6 * unit, y: top - 3 * unit, width: 1.2 * unit, height: 3 * unit))
            }
            let pane = CGRect(x: x + width * (0.2 + rng.unit() * 0.4), y: top + 8 * unit, width: 4.5 * unit, height: 4 * unit)
            if rng.unit() < 0.5 { lit.addRect(pane) }
            x += width + rng.unit() * 3 * unit
        }
        // The tower on the left with its machine room and mast, and the
        // lower block on the right.
        let tower = (x: w * 0.04 + shift, width: 56 * unit, top: h * 0.79)
        block(x: tower.x, width: tower.width, top: tower.top, columns: 5)
        roofs.addRect(CGRect(x: tower.x + 32 * unit, y: tower.top - 7 * unit, width: 16 * unit, height: 7 * unit))
        roofs.addRect(CGRect(x: tower.x + 12 * unit, y: tower.top - 20 * unit, width: 1.3 * unit, height: 20 * unit))
        let low = (x: w * 0.72 + shift, width: 52 * unit, top: h * 0.875)
        block(x: low.x, width: low.width, top: low.top, columns: 5)
        // The pole and its two wires.
        let pole = (x: w * 0.555 + shift, top: h - 104 * unit)
        roofs.addRect(CGRect(x: pole.x - unit, y: pole.top, width: 2 * unit, height: 104 * unit + 12))
        roofs.addRect(CGRect(x: pole.x - 11 * unit, y: pole.top + 6 * unit, width: 22 * unit, height: 1.6 * unit))
        var wires = Path()
        for (side, arm) in [(-1.0, -9.0), (1.0, 9.0)] {
            let end = spot(side < 0 ? -12 : w + 12, pole.top + (side < 0 ? 26 : 12) * unit)
            let hang = spot(pole.x + arm * unit, pole.top + 6 * unit)
            wires.move(to: hang)
            wires.addQuadCurve(to: end, control: spot((hang.x + end.x) / 2, max(hang.y, end.y) + 16 * unit))
        }
        let roof = stage.dark ? fw.hill : fw.hill.opacity(0.92)
        context.stroke(wires, with: .color(roof), lineWidth: max(0.5, 0.8 * unit))
        context.fill(roofs, with: .color(roof))
        context.fill(lit, with: .color(fw.lamp.opacity(stage.dark ? 0.72 : 0.7)))
        context.fill(dim, with: .color((stage.dark ? fw.lamp.mix(with: fw.spark, by: 0.6) : fw.spark).opacity(stage.dark ? 0.22 : 0.55)))

        // December's lights along the tower's roof and the block's: the
        // suits' colors, every other one lit, swapping.
        let turn = Int((time / 0.9).rounded(.down))
        for (start, width, top) in [(tower.x, tower.width, tower.top), (low.x, low.width, low.top)] {
            for k in 0 ..< 9 {
                let u = Double(k) / 8
                let p = spot(start + width * u, top + (1.5 + 2.6 * sin(.pi * u)) * unit)
                let on = (k + turn) % 2 == 0 ? 1.0 : 0.3
                let color = stage.color(k % 5)
                if stage.dark { bloom(color, at: p, radius: 5.5 * unit, alpha: 0.4 * on, in: &context) }
                context.fill(Path(ellipseIn: dot(p, 1.2 * unit)), with: .color(color.opacity(stage.dark ? 0.35 + 0.65 * on : 0.9)))
            }
        }
    }
}
