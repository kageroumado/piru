import SwiftUI

// The Abductor: the second boss in turn (`ArcadeGame.boss(onWave:)`). A
// saucer half the field wide with a pilot under glass and four turrets under
// its rim, fought in five cards (see `Spellbook.abductor`):
//
// 0. It sways across the top; its turrets fire aimed pairs, and its bay drops
//    pods that dive at you.
// 1. Abduct Sign 「Close Encounter」: the tractor beam, a cone under the bay
//    that pulls you up, and laser curtains: columns that warn, then burn.
// 2. Pods, curtains and the beam together.
// 3. Saucer Sign 「Crop Circles」: rings of bullets appear frozen around you,
//    then close in.
// 4. 「Mothership Down」: its rim spins out a spiral, curtains come faster,
//    and it swoops down at you and back.
//
// Shoot the turrets out and their fire stops. The dome is the weak spot:
// shots there do double. Come at it with everything (five-way and both
// wingmen) and it goes furious, the same rule as Bitjelly: red, a denser
// spiral, wider curtains.
//
// This file is only the saucer; the round feeds it time and hits, takes its
// bullets as they are fired, and turns what else it asks for (pods, beams)
// into the fight.

nonisolated struct ArcadeUFO: Sendable {
    struct Turret: Sendable {
        let x: CGFloat
        var hp = 30
        var firedAt: Double
    }

    /// A laser curtain: columns that warn, then burn.
    struct Curtain: Sendable {
        var columns: [CGFloat]
        let warnedAt: Double
        static let warning = 0.9, burning = 0.7
        func firing(at t: Double) -> Bool {
            t - warnedAt > Self.warning && t - warnedAt < Self.warning + Self.burning
        }

        func over(at t: Double) -> Bool {
            t - warnedAt >= Self.warning + Self.burning
        }
    }

    /// What it wants the round to do this step, besides the bullets.
    struct Orders {
        /// Pods leave the bay from here, three abreast.
        var pods: CGPoint?
    }

    var p: CGPoint
    /// The current card's health.
    var hp: Int
    var maxHP: Int
    let start: Double
    var book: Spellbook
    var flash = 0.0
    var dyingAt: Double?
    var furious = false
    var turrets: [Turret]
    var curtain: Curtain?
    var nextCurtainAt: Double
    var beamUntil = -1.0
    var nextBeamAt: Double
    var nextPodsAt: Double
    var fannedAt = 0.0
    var spiralAt = 0.0
    var spiralAngle = 0.0
    var swoopStart: Double?
    var nextSwoopAt: Double
    var nextCircleAt: Double

    /// It is drawn at 1.7× its sprite: well over half the field wide.
    static let scale: CGFloat = 1.7
    static let halfWidth: CGFloat = 66 * scale, halfHeight: CGFloat = 16 * scale
    static let domeCenter = CGPoint(x: 0, y: -14 * scale), domeRadius: CGFloat = 19 * scale

    init(width: CGFloat, hp total: Int, clock: Double) {
        p = CGPoint(x: width / 2, y: -90)
        book = .abductor(total: total, clock: clock)
        hp = book.hp(0)
        maxHP = hp
        start = clock
        nextCircleAt = clock
        turrets = [-48, -18, 18, 48].enumerated().map { Turret(x: $1, firedAt: clock + Double($0) * 0.4) }
        nextCurtainAt = clock + 6
        nextBeamAt = clock + 9
        nextPodsAt = clock + 5
        nextSwoopAt = clock + 12
    }

    private var card: Int { book.index }

    func beaming(at clock: Double) -> Bool {
        dyingAt == nil && clock < beamUntil
    }

    func turretPoint(_ t: Turret) -> CGPoint {
        CGPoint(x: p.x + t.x * Self.scale, y: p.y + 13 * Self.scale)
    }

    // MARK: Moving and firing

    /// One step. What it fires goes straight into `bullets`, the round's own.
    mutating func step(_ dt: Double, clock: Double, ship: CGPoint, size: CGSize, top: CGFloat, density: Double = 1, rng: inout SeededRNG, into bullets: inout [ArcadeBomb]) -> Orders {
        var orders = Orders()
        flash = max(0, flash - dt)
        guard dyingAt == nil else { return orders }
        let t = clock - start
        // In from the top, then a slow sway across; a swoop dips it at you.
        let home = CGPoint(x: size.width / 2 + max(0, size.width / 2 - Self.halfWidth - 8) * CGFloat(sin(t * 0.35)), y: top + 76 + 10 * CGFloat(sin(t * 0.9)))
        var y = -90 + (home.y + 90) * CGFloat(min(1, t / 3))
        if let s = swoopStart {
            let u = (clock - s) / 2.4
            if u >= 1 {
                swoopStart = nil
            } else {
                let deep = max(0, ship.y - 170 - home.y)
                y += deep * CGFloat(sin(u * .pi))
            }
        }
        p = CGPoint(x: home.x, y: y)
        guard t > 3 else { return orders }

        func orb(from q: CGPoint, angle a: Double, speed v: Double, _ kind: BulletKind = .orb, tint: Int = 0) {
            bullets.append(ArcadeBomb(p: q, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint))
        }

        // Turrets: an aimed pair each, staggered.
        let every = card == 4 ? 1.1 : 1.6
        for i in turrets.indices where turrets[i].hp > 0 && clock - turrets[i].firedAt > (furious ? every * 0.7 : every) {
            turrets[i].firedAt = clock
            let q = turretPoint(turrets[i])
            let aim = atan2(ship.y - q.y, ship.x - q.x)
            for spread in [-0.08, 0.08] {
                orb(from: q, angle: aim + spread, speed: 190, .kunai, tint: 3)
            }
        }
        // The bay fans rice at you in the plain attacks, so they press on
        // you after the turrets are shot away.
        if card == 0 || card == 2, clock - fannedAt > (card == 0 ? 1.3 : 1.0) / density {
            fannedAt = clock
            let bay = CGPoint(x: p.x, y: p.y + 14 * Self.scale)
            let aim = atan2(ship.y - bay.y, ship.x - bay.x)
            for w in -2 ... 2 {
                orb(from: bay, angle: aim + Double(w) * 0.13, speed: 165, .rice, tint: 0)
            }
        }
        // Pods out of the bay in the plain attacks.
        if card == 0 || card == 2, clock >= nextPodsAt {
            nextPodsAt = clock + 6
            orders.pods = CGPoint(x: p.x, y: p.y + 18 * Self.scale)
        }
        // Laser curtains: one column always on the ship.
        if let c = curtain, c.over(at: clock) { curtain = nil }
        if card == 1 || card == 2 || card == 4 {
            if curtain == nil, clock >= nextCurtainAt {
                nextCurtainAt = clock + (card == 4 ? 4 : card == 1 ? 5 : 5.5)
                let n = furious ? 5 : 3
                var columns = [ship.x]
                // Tries, not until: on a narrow field the columns already
                // placed can leave no room 50 apart, and the curtain comes
                // with fewer.
                for _ in 0 ..< 64 where columns.count < n {
                    let x = 24 + CGFloat(rng.unit()) * (size.width - 48)
                    if columns.allSatisfy({ abs($0 - x) > 50 }) { columns.append(x) }
                }
                curtain = Curtain(columns: columns, warnedAt: clock)
            }
        }
        // The tractor beam: two seconds, every eight (every four in 「Close Encounter」).
        if card == 1 || card == 2 {
            if clock >= nextBeamAt {
                nextBeamAt = clock + (card == 1 ? 4 : 8)
                beamUntil = clock + 2
            }
        }
        // Saucer Sign 「Crop Circles」: a ring appears frozen round where you
        // are, then closes in; slip out before it does.
        if card == 3, clock >= nextCircleAt {
            nextCircleAt = clock + 2.4 / density
            let n = Int(20 * density)
            for k in 0 ..< n {
                let a = Double(k) / Double(n) * 2 * .pi
                let at = CGPoint(x: ship.x + CGFloat(cos(a)) * 110, y: ship.y + CGFloat(sin(a)) * 110)
                var b = ArcadeBomb(p: at, v: CGVector(dx: -cos(a) * 85, dy: -sin(a) * 85), orb: true, kind: .orb, tint: 4)
                b.wait = 0.9
                bullets.append(b)
            }
        }
        // 「Mothership Down」: the rim spins out a spiral, and it swoops.
        if card == 4 {
            if clock - spiralAt > (furious ? 0.08 : 0.13) / density {
                spiralAt = clock
                spiralAngle += 0.23
                let arms = furious ? 8 : 6
                for k in 0 ..< arms {
                    let a = spiralAngle + Double(k) / Double(arms) * 2 * .pi
                    orb(from: CGPoint(x: p.x + CGFloat(cos(a)) * Self.halfWidth, y: p.y + CGFloat(sin(a)) * Self.halfHeight), angle: a, speed: 120, .rice, tint: furious ? 3 : 4)
                }
            }
            if swoopStart == nil, clock >= nextSwoopAt {
                swoopStart = clock
                nextSwoopAt = clock + 9
            }
        }
        return orders
    }

    // MARK: Being hit

    /// The hull: a flattened ellipse, and the dome above it.
    func hits(_ q: CGPoint, pad: CGFloat = 0) -> Bool {
        guard dyingAt == nil else { return false }
        let dx = (q.x - p.x) / (Self.halfWidth + pad), dy = (q.y - p.y) / (Self.halfHeight + pad)
        return dx * dx + dy * dy < 1 || onDome(q)
    }

    func onDome(_ q: CGPoint) -> Bool {
        hypot(q.x - p.x - Self.domeCenter.x, q.y - p.y - Self.domeCenter.y) < Self.domeRadius && q.y < p.y
    }

    /// Which turret is at `q`, if any is still standing.
    func turret(at q: CGPoint) -> Int? {
        turrets.indices.first { turrets[$0].hp > 0 && abs(q.x - turretPoint(turrets[$0]).x) < 8 * Self.scale && abs(q.y - turretPoint(turrets[$0]).y) < 6 * Self.scale }
    }

    /// Whether a point is inside the tractor beam's cone.
    func inBeam(_ q: CGPoint, bottom: CGFloat, clock: Double) -> Bool {
        let bay = p.y + 16 * Self.scale
        guard beaming(at: clock), q.y > bay else { return false }
        let f = (q.y - bay) / max(1, bottom - bay)
        return abs(q.x - p.x) < 16 + 50 * f
    }
}

// MARK: - Drawing

nonisolated extension ArcadeUFO {
    /// The saucer, as pixel paths on a 3pt grid, centered on the origin.
    private static let px: CGFloat = 3
    private static let hull: Path = cells { x, y in
        let dx = x / 64, dy = y / 13
        return dx * dx + dy * dy < 1 && y > -9
    }

    private static let hullTop: Path = cells { x, y in
        let dx = x / 60, dy = y / 12
        return dx * dx + dy * dy < 1 && y > -9 && y < -3
    }

    private static let rim: Path = cells { x, y in
        let dx = x / 68, dy = y / 5
        return dx * dx + dy * dy < 1
    }

    private static let dome: Path = cells { x, y in
        hypot(x, y + 14) < 19 && y < -6
    }

    private static let bay = Path(CGRect(x: -12, y: 10, width: 24, height: 5))
    /// The underbelly: the hull's lower half, in shadow.
    private static let belly: Path = cells { x, y in
        let dx = x / 64, dy = y / 13
        return dx * dx + dy * dy < 1 && y > 3
    }

    /// Panel seams down the hull.
    private static let seams: Path = cells { x, y in
        let dx = x / 62, dy = y / 12
        return dx * dx + dy * dy < 1 && y > -6 && Int((x + 72) / 3) % 6 == 0
    }

    /// Fins at either end, swept back.
    private static let fins: Path = cells { x, y in
        let ax = abs(x)
        return ax > 60 && ax < 76 && y > -6 + (ax - 60) * 0.5 && y < 2 + (ax - 60) * 0.2
    }

    /// The antenna on the dome.
    private static let antenna = Path(CGRect(x: -1, y: -44, width: 2, height: 12))
    /// Three engine pods under the belly.
    static let pods: [CGFloat] = [-38, 0, 38]
    static let lights: [CGPoint] = stride(from: -60.0, through: 60, by: 12).map { CGPoint(x: $0, y: 0) }

    private static func cells(_ keep: (CGFloat, CGFloat) -> Bool) -> Path {
        var path = Path()
        var y: CGFloat = -40
        while y < 20 {
            var x: CGFloat = -72
            while x < 72 {
                if keep(x + px / 2, y + px / 2) { path.addRect(CGRect(x: x, y: y, width: px, height: px)) }
                x += px
            }
            y += px
        }
        return path
    }

    func draw(in context: inout GraphicsContext, arcade: SkinArcade, clock: Double, bottom: CGFloat) {
        let fury = furious && dyingAt == nil
        let shake = fury ? CGSize(width: 1.5 * sin(clock * 53), height: 1.5 * cos(clock * 47)) : .zero
        // The tractor beam first, under everything.
        if beaming(at: clock) {
            let bay = p.y + 16 * Self.scale
            var cone = Path()
            cone.move(to: CGPoint(x: p.x - 16, y: bay))
            cone.addLine(to: CGPoint(x: p.x + 16, y: bay))
            cone.addLine(to: CGPoint(x: p.x + 66, y: bottom))
            cone.addLine(to: CGPoint(x: p.x - 66, y: bottom))
            cone.closeSubpath()
            let flick = 0.22 + 0.06 * sin(clock * 30)
            context.fill(cone, with: .linearGradient(Gradient(colors: [arcade.pow.opacity(flick), arcade.pow.opacity(0)]), startPoint: CGPoint(x: 0, y: p.y), endPoint: CGPoint(x: 0, y: bottom)))
            for r in 0 ..< 6 {
                let f = (clock * 0.9 + Double(r) / 6).truncatingRemainder(dividingBy: 1)
                let ry = bay + CGFloat(f) * (bottom - bay)
                let half = 16 + 50 * CGFloat(f)
                context.fill(Path(CGRect(x: p.x - half, y: ry, width: half * 2, height: 1.5)), with: .color(arcade.pow.opacity(0.5 * (1 - f))))
            }
        }
        context.drawLayer { layer in
            layer.translateBy(x: p.x + shake.width, y: p.y + shake.height)
            layer.scaleBy(x: Self.scale, y: Self.scale)
            if let dying = dyingAt { layer.opacity = max(0, 1 - (clock - dying) / 1.8) }
            // The pilot under glass: an invader, marching in place.
            let frame = Int(clock * 3) % 2
            let pilot = ArcadeSprite.invaders[0][frame].applying(CGAffineTransform(translationX: 0, y: -15).scaledBy(x: 1.1, y: 1.1))
            layer.fill(pilot, with: .color(arcade.invader))
            // A glint across the glass.
            var glint = Path()
            glint.move(to: CGPoint(x: -12, y: -22))
            glint.addQuadCurve(to: CGPoint(x: -4, y: -30), control: CGPoint(x: -11, y: -28))
            layer.stroke(glint, with: .color(.white.opacity(0.7)), lineWidth: 1.5)
            let outline = ArcadeDraw.outline
            let body = fury ? ArcadeDraw.fury : arcade.wall
            // Its engines: three pods under the belly, burning.
            for x in Self.pods {
                let flame = 5 + 3 * CGFloat(sin(clock * 30 + Double(x)))
                layer.fill(Path(ellipseIn: CGRect(x: x - 5, y: 12, width: 10, height: 6 + flame)), with: .color(arcade.pow.opacity(0.35)))
                layer.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: 13, width: 5, height: 3 + flame * 0.6)), with: .color(arcade.star.opacity(0.8)))
                let pod = Path(roundedRect: CGRect(x: x - 7, y: 7, width: 14, height: 8), cornerRadius: 3)
                layer.stroke(pod, with: .color(outline), lineWidth: 2)
                layer.fill(pod, with: .color(body.mix(with: .black, by: 0.35)))
            }
            // The energy ring round the bay, turning.
            for k in 0 ..< 8 {
                let a = clock * 3 + Double(k) / 8 * 2 * .pi
                let q = CGPoint(x: 16 * CGFloat(cos(a)), y: 14 + 4 * CGFloat(sin(a)))
                layer.fill(Path(ellipseIn: CGRect(x: q.x - 1.5, y: q.y - 1.5, width: 3, height: 3)), with: .color(arcade.snake.opacity(sin(a) > 0 ? 0.9 : 0.4)))
            }
            for shape in [Self.hull, Self.rim, Self.fins] {
                layer.stroke(shape, with: .color(outline), lineWidth: 2.5)
            }
            layer.stroke(Self.dome, with: .color(outline), lineWidth: 2)
            // The antenna, its tip blinking.
            layer.fill(Self.antenna, with: .color(arcade.star.opacity(0.7)))
            layer.fill(Path(ellipseIn: CGRect(x: -2.5, y: -47, width: 5, height: 5)), with: .color(Int(clock * 3) % 2 == 0 ? arcade.raider : arcade.raider.opacity(0.3)))
            layer.fill(Self.dome, with: .color(arcade.snake.opacity(0.35)))
            layer.fill(Self.fins, with: .color(body.mix(with: .black, by: 0.2)))
            layer.fill(Self.hull, with: .color(body))
            layer.fill(Self.belly, with: .color(.black.opacity(0.3)))
            layer.fill(Self.seams, with: .color(.black.opacity(0.25)))
            layer.fill(Self.hullTop, with: .color(.white.opacity(0.22)))
            layer.fill(Self.rim, with: .color(fury ? ArcadeDraw.fury.mix(with: .white, by: 0.25) : arcade.border))
            layer.fill(Self.bay, with: .color(.black.opacity(0.6)))
            // Its rim lights run round.
            let marquee = [arcade.snake, arcade.pow, arcade.star]
            for (k, l) in Self.lights.enumerated() {
                let c = marquee[((k - Int(clock * 10)) % 3 + 3) % 3]
                layer.fill(Path(CGRect(x: l.x - 1.5, y: l.y - 1.5, width: 3, height: 3)), with: .color(c))
            }
            // Turrets under the rim; a dead one is a scorched stub.
            for t in turrets {
                let r = CGRect(x: t.x - 5, y: 9, width: 10, height: 7)
                layer.stroke(Path(r), with: .color(outline), lineWidth: 2)
                layer.fill(Path(r), with: .color(t.hp > 0 ? arcade.raider : .black.opacity(0.7)))
                if t.hp > 0 { layer.fill(Path(CGRect(x: t.x - 1, y: 15, width: 2, height: 4)), with: .color(arcade.star)) }
            }
            if flash > 0 {
                layer.fill(Self.hull, with: .color(.white.opacity(0.3)))
            }
        }
        // The curtain: thin warning lines, then the burn.
        if let c = curtain {
            for x in c.columns {
                if c.firing(at: clock) {
                    let flick = 0.8 + 0.2 * sin(clock * 50)
                    let beam = CGRect(x: x - 7, y: p.y + 16 * Self.scale, width: 14, height: bottom - p.y)
                    context.fill(Path(beam), with: .color(arcade.raider.opacity(0.4 * flick)))
                    context.fill(Path(beam.insetBy(dx: 4.5, dy: 0)), with: .color(arcade.star.opacity(flick)))
                } else if !c.over(at: clock) {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: p.y + 16 * Self.scale))
                    line.addLine(to: CGPoint(x: x, y: bottom))
                    let blink = Int(clock * 12) % 2 == 0 ? 0.9 : 0.4
                    context.stroke(line, with: .color(arcade.raider.opacity(blink)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
        }
    }
}
