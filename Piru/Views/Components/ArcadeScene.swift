import SwiftUI

// The round's parts as plain values, and one frame of it as a value that
// draws itself. The round (`ArcadeGame`) lives on the main actor; the
// backdrop's canvas draws off it, so what crosses over is a snapshot.

// MARK: - Parts

/// A handful of points held in the value itself, for what the round asks
/// for every step and hands to every frame: the wingmen, the guns, the
/// orbitals, the raiders. An array of them would be an allocation each time.
nonisolated struct ArcadeSpots: Sendable, RandomAccessCollection {
    private var points: (CGPoint, CGPoint, CGPoint, CGPoint, CGPoint) = (.zero, .zero, .zero, .zero, .zero)
    private(set) var count = 0

    var startIndex: Int { 0 }
    var endIndex: Int { count }

    subscript(i: Int) -> CGPoint {
        switch i {
        case 0: points.0
        case 1: points.1
        case 2: points.2
        case 3: points.3
        default: points.4
        }
    }

    /// Adds a point; past five, it is dropped.
    mutating func append(_ p: CGPoint) {
        switch count {
        case 0: points.0 = p
        case 1: points.1 = p
        case 2: points.2 = p
        case 3: points.3 = p
        case 4: points.4 = p
        default: return
        }
        count += 1
    }
}

nonisolated struct ArcadeShot: Sendable {
    var p: CGPoint
    var vx: CGFloat
    /// Enemies it can still pass through (Pierce).
    var pierce = 0
}

/// The Missile power-up's rocket: it homes a little and bursts over an area.
nonisolated struct ArcadeRocket: Sendable { var p: CGPoint; var v: CGVector; var age = 0.0 }
/// The shapes a danmaku bullet comes in.
nonisolated enum BulletKind: Sendable {
    case orb
    case big
    case rice
    case kunai
    case star
}

nonisolated struct ArcadeBomb: Sendable {
    var p: CGPoint
    var v: CGVector
    var orb = false
    var kind = BulletKind.orb
    /// Its color: an index into `ArcadeScene.bulletTints`.
    var tint = 0
    /// It has passed close by the ship once already (a graze counts once).
    var grazed = false
    /// Seconds it hangs where it appeared before it moves.
    var wait = 0.0
    /// How fast its heading turns, in radians a second: furious Bitjelly's
    /// flowers curl.
    var curl = 0.0
}
nonisolated struct ArcadePow: Sendable { var p: CGPoint; var kind: ArcadePower; var born: Double; var changedAt = -9.0 }
nonisolated struct ArcadeBurst: Sendable { var p: CGPoint; var age: Double; var life: Double; var color: Color; var reach: CGFloat }
/// The bonus ship across the top, from the second wave.
nonisolated struct ArcadeMothership: Sendable { var p: CGPoint; var vx: CGFloat; var hp = 3; var flash = 0.0 }

/// Five red raiders crossing on a wave; down all five and one drops a POW.
nonisolated struct ArcadeRaid: Sendable {
    var start: Double
    var fromLeft: Bool
    var alive = [Bool](repeating: true, count: 5)
    var fired = [Bool](repeating: false, count: 5)

    func position(_ i: Int, at clock: Double, top: CGFloat, width: CGFloat) -> (CGPoint, Double) {
        let t = clock - start - Double(i) * 0.3
        let x = fromLeft ? -20 + 110 * t : width + 20 - 110 * t
        return (CGPoint(x: x, y: top + 40 + 50 * sin(t * 2.4)), t)
    }
}

/// Bitjelly, from rocuronium, the size of the formation: the first boss in
/// turn, fought in five cards (`Spellbook.bitjelly`).
nonisolated struct ArcadeBoss: Sendable {
    var p: CGPoint
    /// The current card's health.
    var hp: Int
    var maxHP: Int
    let start: Double
    var book: Spellbook
    var beat = 0
    var aimedAt = 0.0
    var flash = 0.0
    var dyingAt: Double?
    var spiralAt = 0.0
    var summonAt = 0.0
    /// You came with everything (Wide at five-way and both wingmen), so it
    /// goes red and fills the screen. Only while you still have it all.
    var furious = false

    init(p: CGPoint, total: Int, start: Double, summonAt: Double) {
        self.p = p
        self.start = start
        self.summonAt = summonAt
        book = .bitjelly(total: total, clock: start)
        hp = book.hp(0)
        maxHP = hp
    }

    static let scale: CGFloat = 2.2
    /// Bitjelly's own beat, so the rings go out on its contractions.
    static let beatPeriod = JellySpecies.bitjelly.beat.period
    static let motion = JellyMotion(period: beatPeriod, amp: JellySpecies.bitjelly.beat.amp, sway: 0, swayPeriod: 1, rise: 0, phase: 0)
}

// MARK: - Snake

/// The snake's temperament, rolled for each run you play: how it roams, how
/// it hunts, and what provoking it is worth. A vengeful one stays set on you
/// through a crash.
nonisolated enum SnakeMood: String, CaseIterable, Sendable, Codable {
    case plain
    case greedy
    case shy
    case vengeful

    /// Step time, as a multiple, while roaming and while hunting.
    var roamPace: Double { self == .greedy ? 0.8 : 1 }
    var huntPace: Double {
        switch self {
        case .shy: 1.3
        case .vengeful: 0.8
        case .plain, .greedy: 1
        }
    }

    /// How fast the risk multiplier climbs while it hunts, as a multiple.
    var riskRate: Double {
        switch self {
        case .shy: 0.6
        case .vengeful: 1.6
        case .plain, .greedy: 1
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .plain: "A snake"
        case .greedy: "A greedy snake!"
        case .shy: "A shy snake"
        case .vengeful: "A vengeful snake!"
        }
    }
}

/// The snake on its 12pt grid. It chases a goal with the three turns the real
/// game allows and never reverses. It may roam the whole screen, so on an open
/// field nothing but its own body can box it in: the screen's edge always
/// leaves a free turn along it. When every way out is closed it crashes, and
/// a new snake drops in at the top. That is the only way it ever resets.
/// A maze's walls and a battle's rivals (`solid`) can close a way out too.
nonisolated struct ArcadeSnake {
    typealias Cell = (x: Int, y: Int)

    static let cell: CGFloat = 12
    static let startLength = 6, maxLength = 48

    var body: [Cell]
    var dir: Cell = (1, 0)
    var food: Cell?
    /// Which of Hebi's foods is out, and the bites or shots it still takes.
    var kind = ArcadeFruit.normal
    var hitsLeft = 1
    /// Where the fruit after this one lands, rolled ahead so the round can
    /// mark the spot before anything is there to shoot, and which it will be.
    var nextFood: Cell?
    var nextKind = ArcadeFruit.normal
    var growth = 0
    /// Set at the start and when the field is resized (`ArcadeGame.remap`).
    var cols: Int, rows: Int
    /// The fruit lands in the sky, above the horizon.
    var skyRows: Int

    /// `bit`: a bite out of a fruit that takes more than one.
    enum Outcome { case moved, ate, bit, crashed(at: CGPoint) }

    init(cols: Int, rows: Int, skyRows: Int) {
        self.cols = cols
        self.rows = rows
        self.skyRows = skyRows
        body = Self.fresh(cols: cols, row: skyRows / 2)
    }

    static func fresh(cols: Int, row: Int) -> [Cell] {
        (0 ..< startLength).map { (x: cols / 2 - $0, y: row) }
    }

    static func center(_ c: Cell) -> CGPoint {
        CGPoint(x: (CGFloat(c.x) + 0.5) * cell, y: (CGFloat(c.y) + 0.5) * cell)
    }

    var head: CGPoint { Self.center(body[0]) }

    func inside(_ c: Cell) -> Bool {
        c.x >= 0 && c.x < cols && c.y >= 0 && c.y < rows
    }

    /// Its own body in the way; the tail cell frees up unless this move eats.
    func blocked(_ c: Cell) -> Bool {
        let eats = food.map { $0 == c } ?? false
        return body.dropLast(eats || growth > 0 ? 0 : 1).contains { $0 == c }
    }

    /// `solid`: cells something else holds, by `ArcadeMaze.key`.
    mutating func step(toward goal: Cell, rng: inout SeededRNG, solid: Set<Int> = []) -> Outcome {
        let h = body[0]
        var best: (Cell, Int)?
        let turns: [Cell] = [dir, (-dir.y, dir.x), (dir.y, -dir.x)]
        for d in turns {
            let next: Cell = (h.x + d.x, h.y + d.y)
            guard inside(next), !blocked(next), !solid.contains(ArcadeMaze.key(next)) else { continue }
            // A little waver, so the path reads as play rather than a ruler.
            let score = abs(next.x - goal.x) + abs(next.y - goal.y) + (rng.unit() < 0.1 ? 2 : 0)
            if best == nil || score < best!.1 { best = (d, score) }
        }
        guard let move = best?.0 else {
            let at = head
            body = Self.fresh(cols: cols, row: 1)
            dir = (1, 0)
            return .crashed(at: at)
        }
        dir = move
        let next: Cell = (h.x + move.x, h.y + move.y)
        body.insert(next, at: 0)
        var outcome = Outcome.moved
        if let f = food, f == next {
            growth += 1
            if hitsLeft > 1 {
                hitsLeft -= 1
                outcome = .bit
            } else {
                food = nil
                outcome = .ate
            }
        }
        if growth > 0, body.count <= Self.maxLength {
            growth -= 1
        } else {
            body.removeLast()
        }
        return outcome
    }

    /// Serves the fruit that was waiting (unless the body has since moved
    /// onto its spot) and rolls the one after it.
    mutating func placeFood(_ rng: inout SeededRNG, solid: Set<Int> = []) {
        let waiting = nextFood.flatMap { c in body.contains { $0 == c } || solid.contains(ArcadeMaze.key(c)) ? nil : c }
        let served = waiting ?? roll(&rng, avoiding: nil, solid: solid)
        food = served
        kind = nextKind
        hitsLeft = kind.hits
        nextFood = roll(&rng, avoiding: served, solid: solid)
        nextKind = ArcadeFruit.roll(&rng)
    }

    private func roll(_ rng: inout SeededRNG, avoiding other: Cell?, solid: Set<Int>) -> Cell {
        for _ in 0 ..< 64 {
            let c: Cell = (Int(rng.next() % UInt64(max(cols, 1))), Int(rng.next() % UInt64(max(skyRows, 1))))
            if !body.contains(where: { $0 == c }), !solid.contains(ArcadeMaze.key(c)), other.map({ $0 != c }) ?? true { return c }
        }
        return (0, 0)
    }
}

// MARK: - A frame

/// One frame of a round, as values: what `ArcadeGame` hands the canvas.
nonisolated struct ArcadeScene: Sendable {
    struct Alien: Sendable { var alien: ArcadeAlien; var hp: Int; var tint: Int; var frame: Int; var p: CGPoint }

    let arcade: SkinArcade
    let size: CGSize
    let clock: Double
    let top: CGFloat
    /// The idle round, with the pilot flying: the ship wears the halo that
    /// asks to be tapped.
    let idle: Bool
    let isOver: Bool

    let snake: [ArcadeSnake.Cell]
    let food: ArcadeSnake.Cell?
    let fruit: ArcadeFruit
    let fruitHits: Int
    let nextFood: ArcadeSnake.Cell?
    let nextFruit: ArcadeFruit
    let foodAt: Double
    let egg: (at: Double, p: CGPoint, fruit: ArcadeFruit)?
    let charmedUntil: Double
    let mood: SnakeMood
    /// A maze wave's walls and a battle's snakes; empty on every other wave.
    let walls: [ArcadeSnake.Cell]
    let rivals: [ArcadeRival]

    /// The formation and the divers as the round holds them: nothing is
    /// copied to hand them over, and `aliens` lists them when someone asks.
    let formation: ArcadeFormation
    let divers: [ArcadeRules.Diver]
    let brood: [BroodJelly]
    let mothership: ArcadeMothership?
    let raiders: ArcadeSpots
    let pows: [ArcadePow]
    let shots: [ArcadeShot]
    let rockets: [ArcadeRocket]
    let missileLevel: Int
    let pierceLevel: Int
    let orbitals: ArcadeSpots
    /// Focus is held: the hitbox shows.
    let focused: Bool
    let hurtAt: Double
    /// When the last bomb went off, for its ring; and a hit waiting on a deathbomb.
    let bombAt: Double
    let pendingHit: Bool
    let bombs: [ArcadeBomb]
    let bursts: [ArcadeBurst]
    let boss: ArcadeBoss?
    let ufo: ArcadeUFO?
    let dragon: ArcadeDragon?
    let hydra: ArcadeHydra?
    /// A named spell card is in play: its circle behind the boss.
    let spellActive: Bool

    let ship: CGPoint
    let wingmen: ArcadeSpots
    let shields: Int
    let shield: Int
    let rollStart: Double
    let invulnerableUntil: Double
    let laserUntil: Double
    let laserSeconds: Double
    let wideLevel: Int
    /// Where each beam starts while the laser is on: the nose, then the wingmen.
    let beams: ArcadeSpots
    let beamReach: CGFloat
    /// Hebi's timed power-ups, each until its own moment on the round's clock.
    let speedUntil: Double
    let ghostUntil: Double
    let magnetUntil: Double
    let slowUntil: Double

    private var rolling: Bool { clock - rollStart < 1.0 }
    private var charmed: Bool { clock < charmedUntil }

    /// Every alien on the field: those in formation, then the divers.
    var aliens: [Alien] {
        formation.presentIndices.map { i in
            let m = formation.members[i]
            return Alien(alien: m.alien, hp: m.hp, tint: m.tint, frame: formation.march, p: formation.center(i))
        } + divers.map { Alien(alien: $0.alien, hp: $0.hp, tint: $0.row, frame: Int($0.age * 6) % 2, p: $0.p) }
    }

    func draw(in context: inout GraphicsContext, dark: Bool) {
        let t = clock
        // The fruit's blast shakes the whole field for half a second.
        // Negative until the fruit is shot, so nothing below fires early.
        let sinceEgg = egg.map { t - $0.at } ?? -1
        if sinceEgg >= 0, sinceEgg < 0.5 {
            let a = 6 * (1 - sinceEgg / 0.5)
            context.translateBy(x: a * sin(t * 90), y: a * cos(t * 73))
        }
        drawWalls(in: &context)
        drawSnake(in: &context, sinceEgg: sinceEgg, dark: dark)
        for r in rivals { drawRival(r, in: &context) }
        drawFormation(in: &context)
        for d in divers {
            drawAlien(Alien(alien: d.alien, hp: d.hp, tint: d.row, frame: Int(d.age * 6) % 2, p: d.p), in: &context)
        }
        let marquee = [arcade.snake, arcade.border, arcade.pow]
        for j in brood {
            ArcadeDraw.brood(j, t: t, bottom: size.height, marquee: marquee, lure: arcade.pow, in: &context)
        }
        if let m = mothership {
            ArcadeDraw.sprite(ArcadeSprite.mothership, at: m.p, color: m.flash > 0 ? arcade.star : arcade.pow, glow: false, in: &context)
            // Its portholes run left to right.
            let lit = Int(t * 8) % ArcadeSprite.mothershipLights.count
            for (k, light) in ArcadeSprite.mothershipLights.enumerated() {
                let r = CGRect(x: m.p.x + light.x - 1, y: m.p.y + light.y - 1, width: 2, height: 2)
                context.fill(Path(r), with: .color(k == lit ? arcade.raider : arcade.star.opacity(0.7)))
            }
        }
        for r in raiders {
            ArcadeDraw.sprite(ArcadeSprite.raider, at: r, color: arcade.raider, glow: false, in: &context)
        }
        for p in pows {
            let at = CGPoint(x: p.p.x + 6 * sin((t - p.born) * 3), y: p.p.y)
            // A shot that turns it swells it for a beat, so the change reads.
            let swell: CGFloat = t - p.changedAt < 0.15 ? 1.25 : 1
            capsule(p.kind, at: at, swell: swell, in: &context)
        }
        drawShots(in: &context)
        for r in rockets {
            // A flickering flame behind it, then the body along its heading.
            let speed = max(1, hypot(r.v.dx, r.v.dy))
            let back = CGPoint(x: r.p.x - r.v.dx / speed * 6, y: r.p.y - r.v.dy / speed * 6)
            let flame: CGFloat = sin(clock * 50 + r.age * 9) > 0 ? 3 : 2
            context.fill(Path(ellipseIn: CGRect(x: back.x - flame, y: back.y - flame, width: flame * 2, height: flame * 2)), with: .color(arcade.pow))
            ArcadeDraw.sprite(ArcadeSprite.rocket, at: r.p, color: arcade.raider, glow: false, rotation: .radians(atan2(r.v.dx, -r.v.dy)), in: &context)
        }
        if spellActive, let at = boss.map({ CGPoint(x: $0.p.x, y: $0.p.y + 6) }) ?? ufo?.p ?? dragon?.pearl ?? hydra.map({ CGPoint(x: $0.body.x, y: $0.body.y + 70) }) {
            drawSpellCircle(at: at, color: boss != nil ? arcade.snake : ufo != nil ? arcade.pow : dragon != nil ? arcade.border : arcade.invader, in: &context)
        }
        if let d = dragon {
            d.draw(in: &context, arcade: arcade, clock: clock)
            if d.dyingAt == nil { healthBar(hp: d.hp, of: d.maxHP, hot: d.hp * 2 < d.maxHP || d.furious, floor: d.book.floor(of: d.maxHP, at: clock), in: &context) }
        }
        if let h = hydra {
            h.draw(in: &context, arcade: arcade, clock: clock)
            if h.dyingAt == nil { healthBar(hp: h.hp, of: h.maxHP, hot: h.hp * 2 < h.maxHP || h.furious, floor: h.book.floor(of: h.maxHP, at: clock), in: &context) }
        }
        if let b = boss { drawBoss(b, in: &context, dark: dark) }
        if let u = ufo {
            u.draw(in: &context, arcade: arcade, clock: clock, bottom: size.height)
            if u.dyingAt == nil { healthBar(hp: u.hp, of: u.maxHP, hot: u.hp * 2 < u.maxHP || u.furious, floor: u.book.floor(of: u.maxHP, at: clock), in: &context) }
        }
        drawBullets(in: &context)
        for b in bursts { ArcadeDraw.burst(at: b.p, age: b.age, life: b.life, color: b.color, reach: b.reach, in: &context) }
        if let egg, sinceEgg < 0.7 {
            // A shockwave ring, and the screen going the fruit's color for a beat.
            let u = sinceEgg / 0.7
            let r = 10 + 170 * CGFloat(1 - pow(1 - u, 2))
            let juice = egg.fruit.color(arcade)
            context.stroke(Path(ellipseIn: CGRect(x: egg.p.x - r, y: egg.p.y - r, width: r * 2, height: r * 2)), with: .color(juice.opacity(0.8 * (1 - u))), lineWidth: 3 * (1 - u) + 1)
            if sinceEgg < 0.3 {
                context.fill(Path(CGRect(x: -20, y: -20, width: size.width + 40, height: size.height + 40)), with: .color(juice.opacity(0.28 * (1 - sinceEgg / 0.3))))
            }
        }
        if clock < slowUntil {
            // Slowed time: the field goes a little cold, pulsing as it runs out.
            let a = slowUntil - clock < 1.5 && Int(clock * 6) % 2 == 0 ? 0.04 : 0.09
            context.fill(Path(CGRect(x: -20, y: -20, width: size.width + 40, height: size.height + 40)), with: .color(arcade.snake.opacity(a)))
        }
        if clock - hurtAt < 0.14 {
            // Hit: the field flashes red for a moment.
            context.fill(Path(CGRect(x: -20, y: -20, width: size.width + 40, height: size.height + 40)), with: .color(arcade.raider.opacity(0.28 * (1 - (clock - hurtAt) / 0.14))))
        }
        let sinceBomb = clock - bombAt
        if sinceBomb < 1 {
            // The bomb: a white flash, and a ring going out from the ship.
            if sinceBomb < 0.15 {
                context.fill(Path(CGRect(x: -20, y: -20, width: size.width + 40, height: size.height + 40)), with: .color(.white.opacity(0.35 * (1 - sinceBomb / 0.15))))
            }
            let r = CGFloat(sinceBomb) * max(size.width, size.height) * 1.1
            for (k, color) in [arcade.pow, arcade.star, arcade.snake].enumerated() {
                let rr = max(0, r - CGFloat(k) * 14)
                context.stroke(Path(ellipseIn: CGRect(x: ship.x - rr, y: ship.y - rr, width: rr * 2, height: rr * 2)), with: .color(color.opacity(0.7 * (1 - sinceBomb))), lineWidth: 4 - CGFloat(k))
            }
        }
        if pendingHit {
            // Hit, with a moment to bomb: the ship flashes red.
            context.fill(Path(ellipseIn: CGRect(x: ship.x - 14, y: ship.y - 14, width: 28, height: 28)), with: .color(arcade.raider.opacity(Int(clock * 30) % 2 == 0 ? 0.7 : 0.3)))
        }
        if !idle { drawPowers(in: &context) }
        guard !isOver else { return }
        drawShip(in: &context, dark: dark)
    }

    private func drawSnake(in context: inout GraphicsContext, sinceEgg: Double, dark: Bool) {
        let t = clock, cell = ArcadeSnake.cell
        // Charmed it wears the invaders' green, flickering as it wears off.
        let charm = charmed && (charmedUntil - t > 2 || Int(t * 8) % 2 == 0)
        var edge = Path()
        for c in snake {
            edge.addRoundedRect(in: CGRect(x: CGFloat(c.x) * cell + 1, y: CGFloat(c.y) * cell + 1, width: cell - 2, height: cell - 2), cornerSize: CGSize(width: 2, height: 2))
        }
        context.stroke(edge, with: .color(ArcadeDraw.outline), lineWidth: 2)
        // Its colors, mixed once rather than for every segment.
        let charmBody = arcade.invader.mix(with: .black, by: 0.3), redBody = arcade.raider.mix(with: .black, by: 0.25)
        let calmHead = moodHead, calmBody = moodBody
        var tail = Path(), tailColor: Color?
        for (k, c) in snake.enumerated() {
            let rect = CGRect(x: CGFloat(c.x) * cell + 1, y: CGFloat(c.y) * cell + 1, width: cell - 2, height: cell - 2)
            let isHead = k == 0
            // Once the fruit is shot it is your enemy, and it turns red from
            // the head back, one segment every 30 ms.
            let red = sinceEgg >= 0 && sinceEgg > Double(k) * 0.03
            let color = switch (isHead, charm, red) {
            case (true, true, _): arcade.invader
            case (false, true, _): charmBody
            case (true, false, true): arcade.raider
            case (false, false, true): redBody
            case (true, false, false): calmHead
            case (false, false, false): calmBody
            }
            if dark, idle, k < 12 {
                context.fill(
                    Path(ellipseIn: rect.insetBy(dx: -6, dy: -6)),
                    with: .radialGradient(Gradient(colors: [color.opacity(isHead ? 0.35 : 0.18), color.opacity(0)]), center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endRadius: rect.width),
                )
            }
            let fade = max(0.45, 0.95 - Double(k) * 0.025)
            // From the twentieth segment on the fade has reached its floor: a
            // long tail of one color goes down in one fill.
            if k >= 20, !isHead, color == tailColor {
                tail.addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2))
                continue
            }
            if k == 20 { tailColor = color }
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(isHead ? 1 : fade)))
            if isHead {
                var eyes = Path()
                eyes.addRect(CGRect(x: rect.minX + rect.width * 0.3 - 1, y: rect.minY + 3, width: 2, height: 2))
                eyes.addRect(CGRect(x: rect.minX + rect.width * 0.7 - 1, y: rect.minY + 3, width: 2, height: 2))
                context.fill(eyes, with: .color(red || charm ? arcade.pow : .black.opacity(0.8)))
            }
        }
        if let tailColor, !tail.isEmpty { context.fill(tail, with: .color(tailColor.opacity(0.45))) }
        if let f = food {
            // It grows in while it ripens, and only blinks once it can be burst.
            let u = min(1, (t - foodAt) / ArcadeRules.ripen)
            // A boss fruit fills its cell and a little more, as Hebi's does.
            let full: CGFloat = fruit == .boss ? 0 : 2
            let inset = full + (cell / 2 - 2) * (1 - u) * 0.7
            let r = CGRect(x: CGFloat(f.x) * cell, y: CGFloat(f.y) * cell, width: cell, height: cell).insetBy(dx: inset, dy: inset)
            // The golden one flickers faster than the rest blink: Hebi's tell.
            let rate = fruit == .golden ? 3.3 : 2.0
            let blink = u < 1 ? 0.55 + 0.45 * u : 0.6 + 0.4 * (sin(t * rate * 6.28) > 0 ? 1 : 0)
            let shape = Path(roundedRect: r, cornerRadius: 2)
            context.stroke(shape, with: .color(ArcadeDraw.outline), lineWidth: 3)
            context.fill(shape, with: .color(fruit.color(arcade).opacity(blink)))
            // What a boss fruit still takes, as pips across it.
            if fruit == .boss, u >= 1 {
                var pips = Path()
                for k in 0 ..< fruitHits {
                    pips.addRect(CGRect(x: r.midX - CGFloat(fruitHits) * 2 + CGFloat(k) * 4 + 0.5, y: r.midY - 1.5, width: 3, height: 3))
                }
                context.fill(pips, with: .color(arcade.star))
            }
        }
        // Where the next one will land, for the player: corner ticks, so it
        // reads as a spot to keep your fire off rather than a fruit.
        if !idle, food != nil, let n = nextFood {
            let r = CGRect(x: CGFloat(n.x) * cell, y: CGFloat(n.y) * cell, width: cell, height: cell)
            var ticks = Path()
            for (x, y, sx, sy) in [(r.minX, r.minY, CGFloat(1), CGFloat(1)), (r.maxX, r.minY, -1, 1), (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)] {
                ticks.move(to: CGPoint(x: x + 4 * sx, y: y))
                ticks.addLine(to: CGPoint(x: x, y: y))
                ticks.addLine(to: CGPoint(x: x, y: y + 4 * sy))
            }
            context.stroke(ticks, with: .color(ArcadeDraw.outline), lineWidth: 3)
            context.stroke(ticks, with: .color(nextFruit.color(arcade).opacity(0.5 + 0.25 * sin(t * 4))), lineWidth: 1.5)
        }
    }

    /// Bullet colors, by `ArcadeBomb.tint`.
    private var bulletTints: [Color] {
        [arcade.border, arcade.snake, arcade.pow, arcade.raider, arcade.invader, arcade.star]
    }

    /// However many bullets there are, they go down as a handful of paths:
    /// one dark edge for all of them, one body per color, one bright core.
    private func drawBullets(in context: inout GraphicsContext) {
        guard !bombs.isEmpty else { return }
        var edges = Path(), cores = Path(), zigzags = Path()
        var bodies = [Path](repeating: Path(), count: 6)
        for b in bombs {
            guard b.orb else {
                ArcadeDraw.addZigzag(to: &zigzags, at: b.p, time: clock)
                continue
            }
            let x = b.p.x, y = b.p.y
            let tint = b.tint % bodies.count
            switch b.kind {
            case .orb:
                bodies[tint].addEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                edges.addEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                cores.addRect(CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
            case .big:
                bodies[tint].addEllipse(in: CGRect(x: x - 7, y: y - 7, width: 14, height: 14))
                edges.addEllipse(in: CGRect(x: x - 8.5, y: y - 8.5, width: 17, height: 17))
                cores.addEllipse(in: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7))
            case .rice:
                let speed = max(1, hypot(b.v.dx, b.v.dy))
                let turn = CGAffineTransform(a: b.v.dx / speed, b: b.v.dy / speed, c: -b.v.dy / speed, d: b.v.dx / speed, tx: x, ty: y)
                bodies[tint].addEllipse(in: CGRect(x: -5, y: -2, width: 10, height: 4), transform: turn)
                edges.addEllipse(in: CGRect(x: -6.5, y: -3.5, width: 13, height: 7), transform: turn)
                cores.addRect(CGRect(x: -2, y: -0.75, width: 4, height: 1.5), transform: turn)
            case .kunai:
                // Its four corners, turned along its heading by hand: adding a
                // path through a transform makes a path to throw away each time.
                let speed = max(1, hypot(b.v.dx, b.v.dy))
                let c = b.v.dx / speed, s = b.v.dy / speed
                func corner(_ px: CGFloat, _ py: CGFloat, _ k: CGFloat, _ l: CGFloat) -> CGPoint {
                    CGPoint(x: x + (px * k) * c - (py * l) * s, y: y + (px * k) * s + (py * l) * c)
                }
                for (k, l, into) in [(CGFloat(1), CGFloat(1), true), (1.35, 1.6, false)] {
                    let tip = corner(6, 0, k, l), a = corner(-2, 2.5, k, l), tail = corner(-5, 0, k, l), d = corner(-2, -2.5, k, l)
                    if into {
                        bodies[tint].move(to: tip)
                        bodies[tint].addLine(to: a)
                        bodies[tint].addLine(to: tail)
                        bodies[tint].addLine(to: d)
                        bodies[tint].closeSubpath()
                    } else {
                        edges.move(to: tip)
                        edges.addLine(to: a)
                        edges.addLine(to: tail)
                        edges.addLine(to: d)
                        edges.closeSubpath()
                    }
                }
                cores.addRect(CGRect(x: -1, y: -0.6, width: 3.5, height: 1.2), transform: CGAffineTransform(a: c, b: s, c: -s, d: c, tx: x, ty: y))
            case .star:
                // Ten points, spun by hand for the same reason; its outline is
                // its own shape a size up, not a disc behind it.
                let spin = clock * 6 + Double(x) * 0.1
                for k in 0 ..< 10 {
                    let r: CGFloat = k % 2 == 0 ? 5.5 : 2.3
                    let a = spin + Double(k) / 10 * 2 * .pi
                    let dx = r * CGFloat(cos(a)), dy = r * CGFloat(sin(a))
                    if k == 0 {
                        bodies[tint].move(to: CGPoint(x: x + dx, y: y + dy))
                        edges.move(to: CGPoint(x: x + dx * 1.4, y: y + dy * 1.4))
                    } else {
                        bodies[tint].addLine(to: CGPoint(x: x + dx, y: y + dy))
                        edges.addLine(to: CGPoint(x: x + dx * 1.4, y: y + dy * 1.4))
                    }
                }
                bodies[tint].closeSubpath()
                edges.closeSubpath()
                cores.addEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
            }
        }
        // The invaders' bombs: every zigzag in two strokes, under the orbs.
        if !zigzags.isEmpty {
            context.stroke(zigzags, with: .color(ArcadeDraw.outline), lineWidth: 3.5)
            context.stroke(zigzags, with: .color(arcade.raider), lineWidth: 1.5)
        }
        context.fill(edges, with: .color(ArcadeDraw.outline))
        for (k, body) in bodies.enumerated() where !body.isEmpty {
            context.fill(body, with: .color(bulletTints[k]))
        }
        context.fill(cores, with: .color(arcade.star.opacity(0.9)))
    }

    /// The snake wears its temperament: cyan, gold, lavender or crimson.
    private var moodHead: Color {
        switch mood {
        case .plain: arcade.snake
        case .greedy: arcade.pow
        case .shy: arcade.star.mix(with: arcade.wall, by: 0.35)
        case .vengeful: arcade.raider.mix(with: .white, by: 0.15)
        }
    }

    private var moodBody: Color {
        mood == .plain ? arcade.snakeBody : moodHead.mix(with: .black, by: 0.3)
    }

    /// A maze's walls, in Hebi's wall violet: one path, lit along the top.
    private func drawWalls(in context: inout GraphicsContext) {
        guard !walls.isEmpty else { return }
        let cell = ArcadeSnake.cell
        var blocks = Path(), lips = Path()
        for c in walls {
            let r = CGRect(x: CGFloat(c.x) * cell, y: CGFloat(c.y) * cell, width: cell, height: cell)
            blocks.addRect(r.insetBy(dx: 0.5, dy: 0.5))
            lips.addRect(CGRect(x: r.minX + 1.5, y: r.minY + 1.5, width: cell - 3, height: 2))
        }
        context.stroke(blocks, with: .color(ArcadeDraw.outline), lineWidth: 2)
        context.fill(blocks, with: .color(arcade.wall))
        context.fill(lips, with: .color(arcade.star.opacity(0.35)))
    }

    /// One of a battle's snakes: Hebi's red, blue and amber, from the tokens.
    private func drawRival(_ rival: ArcadeRival, in context: inout GraphicsContext) {
        let cell = ArcadeSnake.cell
        let color = [arcade.raider, arcade.wall.mix(with: arcade.snake, by: 0.5), arcade.pow][rival.tint % 3]
        var edge = Path()
        for c in rival.body {
            edge.addRoundedRect(in: CGRect(x: CGFloat(c.x) * cell + 1, y: CGFloat(c.y) * cell + 1, width: cell - 2, height: cell - 2), cornerSize: CGSize(width: 2, height: 2))
        }
        context.stroke(edge, with: .color(ArcadeDraw.outline), lineWidth: 2)
        for (k, c) in rival.body.enumerated() {
            let rect = CGRect(x: CGFloat(c.x) * cell + 1, y: CGFloat(c.y) * cell + 1, width: cell - 2, height: cell - 2)
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(k == 0 ? color : color.mix(with: .black, by: 0.25).opacity(max(0.5, 0.95 - Double(k) * 0.03))))
            guard k == 0 else { continue }
            for ex in [0.3, 0.7] {
                context.fill(Path(CGRect(x: rect.minX + rect.width * ex - 1, y: rect.minY + 3, width: 2, height: 2)), with: .color(.black.opacity(0.8)))
            }
        }
    }

    /// The formation, as a handful of paths however many are left in it: one
    /// dark edge for all of them, then one fill per color. They stand on a
    /// grid and never overlap, so this draws what one sprite at a time did.
    private func drawFormation(in context: inout GraphicsContext) {
        guard formation.hasPresent else { return }
        var edges = Path(), cracks = Path(), eyes = Path()
        // By color: invader, wall, border, star, pow, snake, a bomber hit once.
        var fills = [Path](repeating: Path(), count: 7)
        let frame = formation.march
        for i in formation.members.indices where formation.members[i].present {
            let m = formation.members[i], p = formation.center(i)
            let at = CGAffineTransform(translationX: p.x, y: p.y)
            switch m.alien {
            case .plain:
                let sprite = ArcadeSprite.invaders[m.tint % 3][frame]
                edges.addPath(sprite, transform: at)
                fills[m.tint % 3].addPath(sprite, transform: at)
            case .shielded:
                edges.addPath(ArcadeSprite.shielded[frame], transform: at)
                fills[3].addPath(ArcadeSprite.shielded[frame], transform: at)
                if m.hp < m.alien.hp { cracks.addPath(ArcadeSprite.crack, transform: at) }
            case .splitter:
                let halves = ArcadeSprite.splitter[frame]
                edges.addPath(halves.left, transform: at)
                edges.addPath(halves.right, transform: at)
                fills[0].addPath(halves.left, transform: at)
                fills[2].addPath(halves.right, transform: at)
            case .mini:
                edges.addPath(ArcadeSprite.mini[frame], transform: at)
                fills[m.tint == 0 ? 0 : 2].addPath(ArcadeSprite.mini[frame], transform: at)
            case .sniper:
                edges.addPath(ArcadeSprite.sniper[frame], transform: at)
                fills[4].addPath(ArcadeSprite.sniper[frame], transform: at)
                // Its eye looks at you.
                eyes.addPath(ArcadeSprite.sniperEye, transform: CGAffineTransform(translationX: p.x + (ship.x > p.x ? 1 : -1), y: p.y))
            case .bomber:
                edges.addPath(ArcadeSprite.bomber[frame], transform: at)
                fills[m.hp < m.alien.hp ? 6 : 1].addPath(ArcadeSprite.bomber[frame], transform: at)
            case .spinner:
                let turned = at.rotated(by: clock * 3)
                edges.addPath(ArcadeSprite.spinner[frame], transform: turned)
                fills[5].addPath(ArcadeSprite.spinner[frame], transform: turned)
            }
        }
        // Stroked under the fills, so only the half outside the pixels shows.
        context.stroke(edges, with: .color(ArcadeDraw.outline), lineWidth: 2)
        let colors = [arcade.invader, arcade.wall, arcade.border, arcade.star, arcade.pow, arcade.snake, arcade.wall.mix(with: .black, by: 0.3)]
        for (k, fill) in fills.enumerated() where !fill.isEmpty {
            context.fill(fill, with: .color(colors[k]))
        }
        if !cracks.isEmpty { context.fill(cracks, with: .color(.black.opacity(0.75))) }
        if !eyes.isEmpty { context.fill(eyes, with: .color(arcade.raider)) }
    }

    /// Every shot in three fills: a dark edge, the plain ones, the piercing ones.
    private func drawShots(in context: inout GraphicsContext) {
        guard !shots.isEmpty else { return }
        var edges = Path(), plain = Path(), piercing = Path()
        for s in shots {
            edges.addRect(CGRect(x: s.p.x - 2, y: s.p.y - 5, width: 4, height: 10))
            let body = CGRect(x: s.p.x - 1, y: s.p.y - 4, width: 2, height: 8)
            if s.pierce > 0 { piercing.addRect(body) } else { plain.addRect(body) }
        }
        context.fill(edges, with: .color(ArcadeDraw.outline))
        if !plain.isEmpty { context.fill(plain, with: .color(arcade.star)) }
        if !piercing.isEmpty { context.fill(piercing, with: .color(arcade.snake)) }
    }

    private func drawAlien(_ a: Alien, in context: inout GraphicsContext) {
        switch a.alien {
        case .plain:
            ArcadeDraw.sprite(ArcadeSprite.invaders[a.tint % 3][a.frame], at: a.p, color: ArcadeDraw.invaderTint(arcade, row: a.tint), glow: false, in: &context)
        case .shielded:
            ArcadeDraw.sprite(ArcadeSprite.shielded[a.frame], at: a.p, color: arcade.star, glow: false, in: &context)
            if a.hp < a.alien.hp {
                ArcadeDraw.sprite(ArcadeSprite.crack, at: a.p, color: .black.opacity(0.75), glow: false, outlined: false, in: &context)
            }
        case .splitter:
            let halves = ArcadeSprite.splitter[a.frame]
            ArcadeDraw.sprite(halves.left, at: a.p, color: arcade.invader, glow: false, in: &context)
            ArcadeDraw.sprite(halves.right, at: a.p, color: arcade.border, glow: false, in: &context)
        case .mini:
            ArcadeDraw.sprite(ArcadeSprite.mini[a.frame], at: a.p, color: a.tint == 0 ? arcade.invader : arcade.border, glow: false, in: &context)
        case .sniper:
            ArcadeDraw.sprite(ArcadeSprite.sniper[a.frame], at: a.p, color: arcade.pow, glow: false, in: &context)
            // Its eye looks at you.
            ArcadeDraw.sprite(ArcadeSprite.sniperEye, at: CGPoint(x: a.p.x + (ship.x > a.p.x ? 1 : -1), y: a.p.y), color: arcade.raider, glow: false, outlined: false, in: &context)
        case .bomber:
            ArcadeDraw.sprite(ArcadeSprite.bomber[a.frame], at: a.p, color: a.hp < a.alien.hp ? arcade.wall.mix(with: .black, by: 0.3) : arcade.wall, glow: false, in: &context)
        case .spinner:
            ArcadeDraw.sprite(ArcadeSprite.spinner[a.frame], at: a.p, color: arcade.snake, glow: false, rotation: .radians(clock * 3), in: &context)
        }
    }

    private func capsule(_ kind: ArcadePower, at p: CGPoint, swell: CGFloat = 1, in context: inout GraphicsContext) {
        let rect = CGRect(x: p.x - 11 * swell, y: p.y - 8 * swell, width: 22 * swell, height: 16 * swell)
        let shell = Path(roundedRect: rect, cornerRadius: 4)
        context.stroke(shell, with: .color(ArcadeDraw.outline), lineWidth: 2)
        context.fill(shell, with: .color(kind.shell(arcade).opacity(0.9)))
        context.fill(ArcadeSprite.pows[kind]!.applying(CGAffineTransform(translationX: p.x, y: p.y)), with: .color(.black.opacity(0.8)))
    }

    private func drawBoss(_ b: ArcadeBoss, in context: inout GraphicsContext, dark: Bool) {
        let t = clock - b.start, s = ArcadeBoss.scale
        let fury = b.furious && b.dyingAt == nil
        // Furious, it shakes with it.
        let shake = fury ? CGSize(width: 1.5 * sin(clock * 53), height: 1.5 * cos(clock * 47)) : .zero
        let light = fury ? ArcadeDraw.fury : arcade.snake
        let center = CGPoint(x: b.p.x + shake.width, y: b.p.y + shake.height)
        let fade = b.dyingAt.map { max(0, 1 - (clock - $0) / 1.5) } ?? 1
        // Boss dressing round the jelly (her art stays as drawn): an aura that
        // swells with her heartbeat, and a halo of light turning over her bell.
        let beat = max(0, sin(t / ArcadeBoss.beatPeriod * 2 * .pi))
        let aura = 105 + 12 * beat
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - aura, y: center.y - aura * 0.85, width: aura * 2, height: aura * 1.7)),
            with: .radialGradient(Gradient(colors: [light.opacity((0.2 + 0.12 * beat) * fade), light.opacity(0)]), center: center, startRadius: 0, endRadius: aura),
        )
        let haloY = center.y - 22 * s
        context.stroke(Path(ellipseIn: CGRect(x: center.x - 40, y: haloY - 7, width: 80, height: 14)), with: .color(arcade.star.opacity(0.35 * fade)), lineWidth: 1.5)
        for k in 0 ..< 10 {
            let a = t * 1.2 + Double(k) / 10 * 2 * .pi
            let q = CGPoint(x: center.x + 40 * CGFloat(cos(a)), y: haloY + 7 * CGFloat(sin(a)))
            context.fill(Path(CGRect(x: q.x - 1.5, y: q.y - 1.5, width: 3, height: 3)), with: .color((k % 2 == 0 ? arcade.star : light).opacity((sin(a) > 0 ? 0.95 : 0.4) * fade)))
        }
        context.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y)
            layer.scaleBy(x: s, y: s)
            layer.opacity = fade
            guard fury else {
                JellySpecies.bitjelly.draw(in: &layer, time: t, motion: ArcadeBoss.motion, bell: arcade.snake, dark: dark, showFace: true)
                return
            }
            // Red, in a palette of her own rather than a tint over her, so
            // her lights and tendrils keep their definition.
            JellySpecies.drawFuriousBitjelly(in: &layer, time: t, motion: ArcadeBoss.motion, dark: dark)
            // And mad: eyes gone hot under brows that slant down to the middle.
            var eyes = Path(), brows = Path()
            for q in [4, 9] { eyes.addRect(JellySpecies.bitjellyCell(q, 4).union(JellySpecies.bitjellyCell(q, 5))) }
            for (q, r) in [(3, 2), (4, 3), (10, 2), (9, 3)] { brows.addRect(JellySpecies.bitjellyCell(q, r)) }
            layer.fill(eyes, with: .color(arcade.pow))
            layer.fill(brows, with: .color(.black.opacity(0.85)))
        }
        // Her brood's bubbles orbit her, and sparks drift down from her tendrils.
        for k in 0 ..< 6 {
            let a = t * 0.7 + Double(k) / 6 * 2 * .pi
            let q = CGPoint(x: center.x + 92 * CGFloat(cos(a)), y: center.y + 10 + 34 * CGFloat(sin(a)))
            let r: CGFloat = 3 + CGFloat(k % 3)
            context.stroke(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)), with: .color(arcade.star.opacity((sin(a) > 0 ? 0.8 : 0.35) * fade)), lineWidth: 1.2)
            context.fill(Path(CGRect(x: q.x - r * 0.4, y: q.y - r * 0.5, width: 1.5, height: 1.5)), with: .color(arcade.star.opacity(0.9 * fade)))
        }
        for k in 0 ..< 12 {
            let u = (t * 0.35 + Double(k) / 12).truncatingRemainder(dividingBy: 1)
            let x = center.x + CGFloat(sin(Double(k) * 2.1)) * 42 + CGFloat(sin(t * 2 + Double(k))) * 5
            let y = center.y + 14 * s + CGFloat(u) * 140
            context.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color((k % 3 == 0 ? arcade.pow : light).opacity((1 - u) * 0.8 * fade)))
        }
        // A hit flashes the bell white for a frame or two.
        if b.flash > 0 {
            let bell = CGRect(x: b.p.x - 27 * s, y: b.p.y - 20 * s, width: 54 * s, height: 36 * s)
            context.fill(Path(roundedRect: bell, cornerRadius: 12), with: .color(arcade.star.opacity(0.18)))
        }
        guard b.dyingAt == nil else { return }
        healthBar(hp: b.hp, of: b.maxHP, hot: b.hp * 2 < b.maxHP || b.furious, floor: b.book.floor(of: b.maxHP, at: clock), in: &context)
    }

    /// The magic circle behind a boss while it fights a spell card: the field
    /// dims a little, and two rings of glyphs turn against each other.
    private func drawSpellCircle(at c: CGPoint, color: Color, in context: inout GraphicsContext) {
        context.fill(Path(CGRect(x: -20, y: -20, width: size.width + 40, height: size.height + 40)), with: .color(.black.opacity(0.18)))
        for (r, turn, n) in [(CGFloat(92), clock * 0.6, 12), (CGFloat(64), -clock * 0.9, 8)] {
            context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(color.opacity(0.28)), lineWidth: 1.5)
            context.stroke(Path(ellipseIn: CGRect(x: c.x - r + 6, y: c.y - r + 6, width: (r - 6) * 2, height: (r - 6) * 2)), with: .color(color.opacity(0.16)), lineWidth: 1)
            var glyphs = Path()
            for k in 0 ..< n {
                let a = turn + Double(k) / Double(n) * 2 * .pi
                let q = CGPoint(x: c.x + (r - 3) * CGFloat(cos(a)), y: c.y + (r - 3) * CGFloat(sin(a)))
                glyphs.addRect(CGRect(x: -2, y: -2, width: 4, height: 4), transform: CGAffineTransform(translationX: q.x, y: q.y).rotated(by: a + .pi / 4))
            }
            context.fill(glyphs, with: .color(color.opacity(0.4)))
        }
        // A star through the inner ring.
        var star = Path()
        for k in 0 ..< 6 {
            let a = -clock * 0.9 + Double(k * 2 % 5) / 5 * 2 * .pi
            let q = CGPoint(x: c.x + 58 * CGFloat(cos(a)), y: c.y + 58 * CGFloat(sin(a)))
            if k == 0 { star.move(to: q) } else { star.addLine(to: q) }
        }
        context.stroke(star, with: .color(color.opacity(0.2)), lineWidth: 1)
    }

    /// A boss's health, across the whole field, in tenths.
    private func healthBar(hp: Int, of maxHP: Int, hot: Bool, floor: Int = 0, in context: inout GraphicsContext) {
        let bar = CGRect(x: 20, y: top - 26, width: size.width - 40, height: 9)
        let left = CGFloat(max(0, hp)) / CGFloat(maxHP)
        context.fill(Path(bar), with: .color(arcade.star.opacity(0.12)))
        context.fill(Path(CGRect(x: bar.minX, y: bar.minY, width: bar.width * left, height: bar.height)), with: .color(hot ? arcade.raider : arcade.border))
        // The part the card's timer still holds: it can't be shot away yet.
        let held = CGFloat(min(floor, hp)) / CGFloat(maxHP)
        if held > 0 {
            context.fill(Path(CGRect(x: bar.minX, y: bar.minY, width: bar.width * held, height: bar.height)), with: .color(.black.opacity(0.35)))
        }
        var ticks = Path()
        for k in 1 ..< 10 {
            let x = bar.minX + bar.width * CGFloat(k) / 10
            ticks.move(to: CGPoint(x: x, y: bar.minY))
            ticks.addLine(to: CGPoint(x: x, y: bar.maxY))
        }
        context.stroke(ticks, with: .color(.black.opacity(0.45)), lineWidth: 1)
        context.stroke(Path(bar.insetBy(dx: -1.5, dy: -1.5)), with: .color(arcade.star.opacity(0.7)), lineWidth: 1.5)
    }

    /// What you are carrying, in the bottom-left corner: a capsule per power,
    /// pips for the spread's level, a draining bar for the timed ones.
    private func drawPowers(in context: inout GraphicsContext) {
        let t = clock
        var held: [(ArcadePower, Double?, Int)] = []
        if wideLevel > 0 { held.append((.wide, nil, wideLevel)) }
        if missileLevel > 0 { held.append((.missile, nil, missileLevel)) }
        if pierceLevel > 0 { held.append((.pierce, nil, pierceLevel)) }
        if !orbitals.isEmpty { held.append((.orbitals, nil, orbitals.count / 2)) }
        if !wingmen.isEmpty { held.append((.wingmen, nil, shields)) }
        if shield > 0 { held.append((.shield, nil, shield)) }
        if t < laserUntil { held.append((.laser, (laserUntil - t) / laserSeconds, 0)) }
        if charmed { held.append((.charm, (charmedUntil - t) / 10, 0)) }
        for (power, until) in [(ArcadePower.speed, speedUntil), (.ghost, ghostUntil), (.magnet, magnetUntil), (.slow, slowUntil)] where t < until {
            held.append((power, (until - t) / (power.duration ?? 1), 0))
        }
        for (i, (power, left, pips)) in held.enumerated() {
            // Eight to a row, the second row above the first.
            let at = CGPoint(x: 26 + CGFloat(i % 8) * 30, y: size.height - 46 - CGFloat(i / 8) * 28)
            capsule(power, at: at, in: &context)
            let below = at.y + 11
            if let left {
                let bar = CGRect(x: at.x - 11, y: below, width: 22, height: 2)
                context.fill(Path(bar), with: .color(arcade.star.opacity(0.2)))
                context.fill(Path(CGRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(max(0, min(1, left))), height: bar.height)), with: .color(arcade.star))
            }
            for k in 0 ..< pips {
                context.fill(Path(CGRect(x: at.x - 9 + CGFloat(k) * 5, y: below, width: 3, height: 3)), with: .color(arcade.snake))
            }
        }
    }

    private func drawShip(in context: inout GraphicsContext, dark: Bool) {
        let t = clock
        // The laser, from each gun to the top of the field, as wide as Wide makes it.
        if t < laserUntil, !rolling {
            let flick = 0.8 + 0.2 * sin(t * 50)
            for b in beams {
                let beam = CGRect(x: b.x - 4 - beamReach, y: 0, width: 8 + beamReach * 2, height: b.y)
                context.fill(Path(beam), with: .color(arcade.border.opacity(0.35 * flick)))
                context.fill(Path(beam.insetBy(dx: 2.5 + beamReach * 0.75, dy: 0)), with: .color(arcade.star.opacity(flick)))
            }
        }
        // Blinks while it cannot be hit; a roll turns it over and lifts it.
        guard !(t < invulnerableUntil && Int(t * 10) % 2 == 1) else { return }
        if idle {
            // The invitation to take it: a breathing halo, and a ring that goes
            // out from it every four seconds. In light mode too.
            let breath = 0.5 + 0.5 * sin(t * 2.4)
            let r: CGFloat = 26
            context.fill(
                Path(ellipseIn: CGRect(x: ship.x - r, y: ship.y - r, width: r * 2, height: r * 2)),
                with: .radialGradient(Gradient(colors: [arcade.snake.opacity((dark ? 0.35 : 0.25) + 0.2 * breath), arcade.snake.opacity(0)]), center: ship, startRadius: 0, endRadius: r),
            )
            let pulse = (t / 4).truncatingRemainder(dividingBy: 1)
            if pulse < 0.4 {
                let u = pulse / 0.4, ring = 12 + 22 * u
                context.stroke(Path(ellipseIn: CGRect(x: ship.x - ring, y: ship.y - ring, width: ring * 2, height: ring * 2)), with: .color(arcade.snake.opacity(0.6 * (1 - u))), lineWidth: 1.5)
            }
        }
        // The magnet: a ring drawing in toward the ship, as far out as it pulls.
        if t < magnetUntil {
            let pull = 1 - (t * 1.2).truncatingRemainder(dividingBy: 1)
            let ring = 18 + (ArcadeRules.magnetReach - 18) * pull
            context.stroke(Path(ellipseIn: CGRect(x: ship.x - ring, y: ship.y - ring, width: ring * 2, height: ring * 2)), with: .color(arcade.raider.opacity(0.4 * (1 - pull))), lineWidth: 1.5)
        }
        // A ghost is half there, and flickers back as it wears off.
        let ghost = t < ghostUntil && (ghostUntil - t > 1.5 || Int(t * 8) % 2 == 0)
        context.opacity = ghost ? 0.4 : 1
        defer { context.opacity = 1 }
        let u = min(1, (t - rollStart) / 1.0)
        let lift: CGFloat = rolling ? 1 + 0.5 * CGFloat(sin(u * .pi)) : 1
        let spin: Angle = rolling ? .radians(u * 2 * .pi) : .zero
        for (i, w) in wingmen.enumerated() {
            ArcadeDraw.sprite(ArcadeSprite.wingman, at: w, color: arcade.snake, glow: false, rotation: spin, scale: lift, in: &context)
            if i < shields {
                context.stroke(Path(ellipseIn: CGRect(x: w.x - 9, y: w.y - 9, width: 18, height: 18)), with: .color(arcade.snake.opacity(0.5 + 0.3 * sin(t * 6))), lineWidth: 1.2)
            }
        }
        ArcadeDraw.ship(at: ship, arcade: arcade, time: t, glow: dark && !idle, rotation: spin, scale: lift, in: &context)
        // Only the core can be hit: focus shows it, and so does a boss's fury.
        if focused || boss?.furious == true || ufo?.furious == true {
            let core = CGRect(x: ship.x - 3, y: ship.y - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: core.insetBy(dx: -1.5, dy: -1.5)), with: .color(arcade.raider))
            context.fill(Path(ellipseIn: core), with: .color(arcade.star))
        }
        // Orbitals: little suns on their track.
        for o in orbitals {
            let r = CGRect(x: o.x - 4, y: o.y - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(ArcadeDraw.outline))
            context.fill(Path(ellipseIn: r), with: .color(arcade.pow))
            context.fill(Path(ellipseIn: r.insetBy(dx: 2.5, dy: 2.5)), with: .color(arcade.star))
        }
        // The bubble: a ring per layer.
        for k in 0 ..< shield {
            let r = (15 + CGFloat(k) * 3.5) * lift
            let ring = Path(ellipseIn: CGRect(x: ship.x - r, y: ship.y - r, width: r * 2, height: r * 2))
            context.stroke(ring, with: .color(ArcadeDraw.outline), lineWidth: 3)
            context.stroke(ring, with: .color(arcade.snake.opacity(0.6 + 0.3 * sin(t * 6 + Double(k)))), lineWidth: 1.5)
        }
    }
}
