import SwiftUI

// Ryūjin: the third boss in turn, the dragon king of the sea, a long
// jade dragon who winds across the top half, his body following the path
// his head has taken. He carries a tide jewel, the pearl that leads him, and
// only the pearl takes damage: his scales and his head turn shots aside, so
// you chase the pearl. Touching any of him hurts. Fought in five cards (see
// `Spellbook.ryujin`):
//
// 0. His head spits fans of fire; his body sheds rice to the sides.
// 1. Dragon Sign 「Coiling Heavens」: he coils into a turning ring round the
//    middle of the sky, and every scale fires outward.
// 2. The same as the first, faster.
// 3. Storm Sign 「Rain of the Dragon King」: slanting rain from the top of
//    the sky while the head spits fans.
// 4. Tide Sign 「Ebb and Flow」: the pearl pours out a two-armed spiral that
//    turns one way and then the other, and scales tear off and fly at you.
//
// Like the Abductor this is only the dragon; the round feeds it time and
// hits and takes its bullets as they are fired.

nonisolated struct ArcadeDragon: Sendable {
    /// Seconds between the head's fans of fire, by card (he holds it while he coils).
    private static let fanEvery = [1.2, 0, 0.9, 1.6, 2.2]
    static let segments = 24
    /// How many path samples apart two scales sit.
    static let spacing = 8
    static let headRadius: CGFloat = 22, scaleRadius: CGFloat = 9, pearlRadius: CGFloat = 11
    /// How far ahead of the neck his skull sits.
    static let skull: CGFloat = 28

    var head: CGPoint
    /// Where the head has been, newest first: the body lies along it.
    var trail: [CGPoint]
    /// The scales, head to tail, laid along the trail once a step: every
    /// shot asks where they are.
    private(set) var body: [CGPoint] = []
    var hp: Int
    var maxHP: Int
    let start: Double
    var book: Spellbook
    var flash = 0.0
    var dyingAt: Double?
    var furious = false
    var sampleAt = 0.0
    var fannedAt = 0.0
    var shedAt = 0.0
    var rainAt = 0.0
    var ringAt = 0.0
    var spiralAt = 0.0
    /// Where along its winding it is; faster in its last card.
    var travel = 0.0

    init(width _: CGFloat, top: CGFloat, hp total: Int, clock: Double) {
        head = CGPoint(x: -60, y: top + 80)
        trail = Array(repeating: head, count: Self.segments * Self.spacing + 1)
        book = .ryujin(total: total, clock: clock)
        hp = book.hp(0)
        maxHP = hp
        start = clock
        body = [CGPoint](repeating: head, count: Self.segments)
        layBody()
    }

    private var card: Int { book.index }

    /// The field was resized: his head and the path behind it move with
    /// it (`move`), and his scales are laid along it again.
    mutating func remap(_ move: (CGPoint) -> CGPoint) {
        head = move(head)
        for i in trail.indices { trail[i] = move(trail[i]) }
        layBody()
    }

    private mutating func layBody() {
        for i in 0 ..< Self.segments {
            body[i] = spine(min(trail.count - 1, (i + 1) * Self.spacing))
        }
    }

    /// Where his body lies `k` samples back along his path: on the path,
    /// rippled side to side by a wave running down to the tail, so he flies
    /// like a dragon rather than swimming like a fish.
    func spine(_ k: Int) -> CGPoint {
        let a = trail[max(0, k - 2)], b = trail[min(trail.count - 1, k + 2)]
        guard a != b else { return trail[k] }
        let along = atan2(a.y - b.y, a.x - b.x)
        let swing = 8 * min(1, Double(k) / 24) * sin(Double(k) * 0.11 - travel * 6)
        return CGPoint(x: trail[k].x - sin(along) * swing, y: trail[k].y + cos(along) * swing)
    }

    /// The way the head points.
    var facing: Double {
        let next = trail.count > 3 ? trail[3] : head
        return head == next ? 0 : atan2(head.y - next.y, head.x - next.x)
    }

    /// The pearl, held out ahead of his jaws, bobbing.
    var pearl: CGPoint {
        let a = facing, bob = 7 * sin(travel * 3)
        return CGPoint(x: head.x + cos(a) * 78 - sin(a) * bob, y: head.y + sin(a) * 78 + cos(a) * bob)
    }

    // MARK: Moving and firing

    /// One step. What he fires goes straight into `bullets`, the round's own.
    mutating func step(_ dt: Double, clock: Double, ship: CGPoint, size: CGSize, top: CGFloat, density: Double, rng: inout SeededRNG, into bullets: inout [ArcadeBomb]) {
        flash = max(0, flash - dt)
        guard dyingAt == nil else { return }
        let t = clock - start
        // Where he winds: a figure across the top half; coiled for 「Coiling Heavens」.
        travel += dt * (card == 4 ? 1.35 : 1)
        let middle = CGPoint(x: size.width / 2, y: top + 150)
        let want = if card == 1 {
            CGPoint(x: middle.x + 105 * CGFloat(cos(travel * 1.6)), y: middle.y + 105 * CGFloat(sin(travel * 1.6)))
        } else {
            CGPoint(x: size.width / 2 + (size.width / 2 - 40) * CGFloat(sin(travel * 0.7)), y: top + 110 + 70 * CGFloat(sin(travel * 1.3)))
        }
        // He swims toward where he wants to be rather than jumping there.
        let k = CGFloat(min(1, dt * (t < 3 ? 1.5 : 4)))
        head = CGPoint(x: head.x + (want.x - head.x) * k, y: head.y + (want.y - head.y) * k)
        sampleAt -= dt
        if sampleAt <= 0 {
            sampleAt = 1.0 / 60
            trail.removeLast()
            trail.insert(head, at: 0)
        }
        layBody()
        guard t > 3 else { return }

        func bullet(_ from: CGPoint, _ a: Double, _ v: Double, _ kind: BulletKind = .orb, tint: Int, curl: Double = 0) {
            bullets.append(ArcadeBomb(p: from, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint, curl: curl))
        }
        // His jaws, at the end of the snout.
        let mouth = CGPoint(x: head.x + cos(facing) * 60, y: head.y + sin(facing) * 60)
        let aim = atan2(ship.y - mouth.y, ship.x - mouth.x)

        // The head breathes a fan of fire (not while he coils).
        let fanEvery = Self.fanEvery[card]
        if card != 1, clock - fannedAt > fanEvery {
            fannedAt = clock
            let ways = card == 2 ? 7 : 5
            for w in 0 ..< ways {
                bullet(mouth, aim + (Double(w) - Double(ways - 1) / 2) * 0.15, 220, .kunai, tint: 3)
            }
        }
        switch card {
        case 0, 2:
            // A scale sheds rice to both sides of the body.
            if clock - shedAt > (card == 2 ? 0.45 : 0.8) / density {
                shedAt = clock
                let i = Int(rng.next() % UInt64(Self.segments - 1)) + 1
                let a = atan2(body[i].y - body[i - 1].y, body[i].x - body[i - 1].x)
                bullet(body[i], a - .pi / 2, 110, .rice, tint: 1)
                bullet(body[i], a + .pi / 2, 110, .rice, tint: 1)
            }
        case 1:
            // 「Coiling Heavens」: every scale fires outward from the ring's middle.
            if clock - ringAt > 0.55 / density {
                ringAt = clock
                // Two scales in three, so his longer body fires as many as it did.
                for i in body.indices where i % 3 != 2 {
                    let q = body[i]
                    bullet(q, atan2(q.y - middle.y, q.x - middle.x), 95, tint: 1)
                }
            }
        case 3:
            // 「Rain of the Dragon King」: rain slanting in from the top of the sky.
            if clock - rainAt > 0.09 / density {
                rainAt = clock
                let x = -40 + CGFloat(rng.unit()) * (size.width + 40)
                bullets.append(ArcadeBomb(p: CGPoint(x: x, y: -6), v: CGVector(dx: 55, dy: 170 + rng.unit() * 50), orb: true, kind: .rice, tint: 1))
            }
        default:
            // 「Ebb and Flow」: the pearl's spiral turns one way, then back.
            if clock - spiralAt > 0.09 / density {
                spiralAt = clock
                let turn = Int(t / 3).isMultiple(of: 2) ? 1.0 : -1.0
                let a = t * 2.1 * turn
                for arm in 0 ..< 2 {
                    bullet(pearl, a + Double(arm) * .pi, 105, tint: arm == 0 ? 5 : 0)
                }
            }
            if clock - shedAt > 0.8 / density {
                shedAt = clock
                let q = body[Int(rng.next() % UInt64(Self.segments))]
                bullet(q, atan2(ship.y - q.y, ship.x - q.x), 140, .big, tint: 1)
            }
        }
    }

    // MARK: Being hit

    /// The tide jewel: the only place he can be hurt.
    func pearlHit(_ q: CGPoint, pad: CGFloat = 0) -> Bool {
        dyingAt == nil && hypot(q.x - pearl.x, q.y - pearl.y) < Self.pearlRadius + pad
    }

    /// His head and armored body: a shot that lands here is turned aside.
    func bodyHit(_ q: CGPoint, pad: CGFloat = 0) -> Bool {
        let a = facing, skull = CGPoint(x: head.x + cos(a) * Self.skull, y: head.y + sin(a) * Self.skull)
        return dyingAt == nil && (hypot(q.x - skull.x, q.y - skull.y) < Self.headRadius + pad
            || body.contains { hypot(q.x - $0.x, q.y - $0.y) < Self.scaleRadius + pad })
    }
}

// MARK: - Drawing

private nonisolated enum DragonArt {
    /// His head in profile, facing right: branched antlers, a heavy brow, a
    /// horse's muzzle with a raised nostril, a gold jaw and a beard. The neck
    /// joins at the left, four columns in, on the middle row.
    static let headPixel: CGFloat = 2.2
    static let neckColumn: CGFloat = 4
    static let head = ArcadeSprite.art([
        "...G..G.......G..G................",
        "...GG.GG.....GG.GG................",
        "....GGGG......GGG.................",
        "......GGG...GGG...................",
        ".........GGGG.....................",
        "..........GG......................",
        ".......DDDHHHDD...................",
        ".....DDHHHHHHHHD..........DDD.....",
        "....DHHHHHHHHHHHD.......DHHHHD....",
        "...DHHHHDDDDDHHHHDDDDDDDHHHHHHD...",
        "...HHHHDEEEEKDHHHHHHHHHHHHHKHHHD..",
        "...HHHHHDEEKDHHHHHHHHHHHHHHHHHHD..",
        "...HHHHHHDDDHHHHHHHHHHHHHHHHHHD...",
        "...HHHHDHHHHHHHHHHHHHHHHHHHHHD....",
        "...HHHHDDHHHHHHDDDDDDDDDDDDDD.....",
        "...HHHHDDHHHHBBBBBBBBBBBBBWD......",
        "...DHHHDDHHHBBBBBBBBBBBBBW........",
        "....DHHHDDBBBBBBBBBBBBBB..........",
        ".....DDDDBBBBBBBBB................",
        ".......MMBBBMM....................",
        "......MMMMMMMM....................",
        ".......MMMMMM.....................",
        "........MMMM......................",
        ".........MM.......................",
    ], pixel: headPixel)
    /// The same with his jaws open, breathing fire.
    static let headOpen = ArcadeSprite.art([
        "...G..G.......G..G................",
        "...GG.GG.....GG.GG................",
        "....GGGG......GGG.................",
        "......GGG...GGG...................",
        ".........GGGG.....................",
        "..........GG......................",
        ".......DDDHHHDD...................",
        ".....DDHHHHHHHHD..........DDD.....",
        "....DHHHHHHHHHHHD.......DHHHHD....",
        "...DHHHHDDDDDHHHHDDDDDDDHHHHHHD...",
        "...HHHHDEEEEKDHHHHHHHHHHHHHKHHHD..",
        "...HHHHHDEEKDHHHHHHHHHHHHHHHHHHD..",
        "...HHHHHHDDDHHHHHHHHHHHHHHHHHHD...",
        "...HHHHDHHHHHHHHHHHHHHHHHHHHHD....",
        "...HHHHDDHHHHHHWRWRWRWRWRWRWD.....",
        "...HHHHDDHHHHRRRRRRRRRRRRRRR......",
        "...DHHHDDHHHRRRRRRRRRRRRRR........",
        "....DHHHDDBBWRWRWRWRWRWB..........",
        ".....DDDDBBBBBBBBBBBBBB...........",
        ".......MMBBBMM....................",
        "......MMMMMMMM....................",
        ".......MMMMMM.....................",
        "........MMMM......................",
        ".........MM.......................",
    ], pixel: headPixel)
    /// A foot: three gold talons spread from a jade pad, talons down.
    static let claw = ArcadeSprite.art([".HHH.", "HHHHH", "G.G.G", "G.G.G"], pixel: 2.4)
    /// A tuft of mane or tail, tip up.
    static let tuft = ArcadeSprite.art(["M..M..", "MM.MM.", "MMMMM.", ".MMMM.", "..MMM.", "...M.."], pixel: 2.2)
}

nonisolated extension ArcadeDragon {
    func draw(in context: inout GraphicsContext, arcade: SkinArcade, clock: Double) {
        let fury = furious && dyingAt == nil
        // Fury keeps his colors: it shows in a gold mane, white-hot eyes and a red glow.
        let jade = arcade.snake, belly = arcade.pow
        let palette: [Character: Color] = [
            "H": jade, "D": arcade.snakeBody, "G": arcade.pow, "B": belly, "M": fury ? arcade.pow : arcade.raider,
            "E": fury ? arcade.star : arcade.pow, "K": .black, "W": arcade.star, "R": arcade.raider.mix(with: .black, by: 0.55),
        ]
        let n = trail.count
        // Dying, he comes apart from the tail up.
        let gone = dyingAt.map { min(1, (clock - $0) / 1.8) } ?? 0
        let last = Int(Double(n - 1) * (1 - gone))
        guard last > 0 else { return }
        let points = (0 ... last).map(spine)
        func radius(_ k: Int) -> CGFloat {
            // Slim all along, tapering to the tail.
            let u = CGFloat(k) / CGFloat(n - 1)
            return 9 * (1.1 - 0.6 * u * u)
        }
        func angle(_ k: Int) -> Double {
            let a = points[max(0, k - 2)], b = points[min(last, k + 2)]
            return a == b ? facing : atan2(a.y - b.y, a.x - b.x)
        }
        /// His back is always the side toward the top of the screen.
        func dorsal(_ k: Int) -> Double {
            let a = angle(k) - .pi / 2
            return sin(a) > 0 ? a + .pi : a
        }
        func off(_ k: Int, _ a: Double, _ d: CGFloat) -> CGPoint {
            CGPoint(x: points[k].x + cos(a) * d, y: points[k].y + sin(a) * d)
        }
        // A glow under him; red when furious.
        var glow = Path()
        for k in stride(from: 0, through: last, by: 5) {
            let r = radius(k) + 10
            glow.addEllipse(in: CGRect(x: points[k].x - r, y: points[k].y - r, width: r * 2, height: r * 2))
        }
        context.fill(glow, with: .color(fury ? ArcadeDraw.fury.opacity(0.2) : jade.opacity(0.07)))
        // Four legs, behind the body: a limb reaching down and back, a foot of
        // spread talons, striding.
        var limbs = Path()
        var feet: [(CGPoint, Double)] = []
        for k in [n * 14 / 100, n * 50 / 100] where k <= last {
            let b = dorsal(k) + .pi, back = angle(k) + .pi
            for (i, side) in [-1.0, 1.0].enumerated() {
                let stride = 0.35 * sin(travel * 7 + Double(i) * .pi)
                let reach = b + (back - b) * 0.35 + stride * side
                let hip = off(k, angle(k), CGFloat(side) * 5)
                let knee = CGPoint(x: hip.x + cos(reach) * 13, y: hip.y + sin(reach) * 13)
                limbs.move(to: hip)
                limbs.addLine(to: knee)
                feet.append((CGPoint(x: knee.x + cos(reach) * 4, y: knee.y + sin(reach) * 4), reach))
            }
        }
        context.stroke(limbs, with: .color(ArcadeDraw.outline), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        context.stroke(limbs, with: .color(arcade.snakeBody), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        for (p, a) in feet {
            ArcadeDraw.pixelArt(DragonArt.claw, at: p, rotation: .radians(a - .pi / 2), palette: palette, in: &context)
        }
        // The body: one slim tube, a dark edge, a gold belly on the lower side, jade above.
        var edge = Path(), gold = Path(), hide = Path()
        for k in 0 ... last {
            let q = points[k], r = radius(k)
            edge.addEllipse(in: CGRect(x: q.x - r - 2.5, y: q.y - r - 2.5, width: r * 2 + 5, height: r * 2 + 5))
            gold.addEllipse(in: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2))
            let top = off(k, dorsal(k), r * 0.3), j = r * 0.78
            hide.addEllipse(in: CGRect(x: top.x - j, y: top.y - j, width: j * 2, height: j * 2))
        }
        context.fill(edge, with: .color(ArcadeDraw.outline))
        context.fill(gold, with: .color(belly))
        context.fill(hide, with: .color(jade))
        // Belly plates and a row of scales.
        var plates = Path(), scales = Path()
        for k in stride(from: 2, to: last, by: 5) {
            let b = dorsal(k) + .pi, r = radius(k)
            let mid = off(k, b, r * 0.75)
            plates.move(to: CGPoint(x: mid.x - cos(b) * r * 0.25, y: mid.y - sin(b) * r * 0.25))
            plates.addLine(to: CGPoint(x: mid.x + cos(b) * r * 0.25, y: mid.y + sin(b) * r * 0.25))
            let sc = off(k, dorsal(k), r * 0.15)
            scales.addRect(CGRect(x: sc.x - 1.5, y: sc.y - 1.5, width: 3, height: 3))
        }
        context.stroke(plates, with: .color(.black.opacity(0.3)), lineWidth: 1.5)
        context.fill(scales, with: .color(arcade.snakeBody))
        // A red mane all down his back, streaming behind him.
        for k in stride(from: 6, to: last - 8, by: 9) {
            let d = dorsal(k), r = radius(k), back = angle(k) + .pi
            let tip = d + remainder(back - d, 2 * .pi) * 0.45 + 0.25 * sin(clock * 5 + Double(k) * 0.4)
            ArcadeDraw.pixelArt(DragonArt.tuft, at: off(k, d, r + 3), rotation: .radians(tip + .pi / 2), scale: 0.45 + r / 22, palette: palette, in: &context)
        }
        if gone == 0 {
            // A tuft at the tip of his tail.
            let a = angle(last)
            ArcadeDraw.pixelArt(DragonArt.tuft, at: off(last, a + .pi, 8), rotation: .radians(a + .pi + .pi / 2 + 0.3 * sin(clock * 6)), scale: 1.3, palette: palette, in: &context)
        }
        // The head, upright whichever way he swims, with his mane and whiskers;
        // his jaws open as he breathes fire.
        let f = facing, px = DragonArt.headPixel
        let open = clock - fannedAt < 0.4 || (book.index == 4 && dyingAt == nil)
        context.drawLayer { layer in
            layer.translateBy(x: head.x, y: head.y)
            layer.rotate(by: .radians(f))
            if cos(f) < 0 { layer.scaleBy(x: 1, y: -1) }
            for (i, y) in [-16.0, -6.0, 4.0, 13.0].enumerated() {
                let sway = 0.35 * sin(clock * 5 + Double(i) * 1.3)
                ArcadeDraw.pixelArt(DragonArt.tuft, at: CGPoint(x: -4 - Double(i % 2) * 5, y: y), rotation: .radians(-.pi / 2 + sway), scale: 1.5, palette: palette, in: &layer)
            }
            // The sprite's neck column sits on his neck.
            let center = CGPoint(x: (17 - DragonArt.neckColumn) * px, y: 0)
            // No flash here: only the pearl is hurt, and it flashes.
            ArcadeDraw.pixelArt(open ? DragonArt.headOpen : DragonArt.head, at: center, palette: palette, in: &layer)
            for side in [-1.0, 1.0] {
                var whisker = Path()
                for k in 0 ..< 24 {
                    let d = Double(k) * 3.2
                    let wave = side * (3 + d * 0.32) + 4 * sin(clock * 5 - Double(k) * 0.5)
                    whisker.addRect(CGRect(x: 60 - d - 1, y: 1 + wave - 1, width: 2, height: 2))
                }
                layer.fill(whisker, with: .color(arcade.star.opacity(0.85)))
            }
        }
        // The pearl: a glow, the jewel, a ring of light round it, a glint.
        let p = pearl, pulse = 1 + 0.15 * CGFloat(sin(clock * 6))
        let halo = 22 * pulse
        context.fill(
            Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
            with: .radialGradient(Gradient(colors: [arcade.border.opacity(0.45), arcade.border.opacity(0)]), center: p, startRadius: 0, endRadius: halo),
        )
        let jewel = Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
        context.stroke(jewel, with: .color(ArcadeDraw.outline), lineWidth: 2.5)
        context.fill(jewel, with: .radialGradient(Gradient(colors: [arcade.star, arcade.border.mix(with: .white, by: 0.5), arcade.border]), center: CGPoint(x: p.x - 3, y: p.y - 3), startRadius: 0, endRadius: 11))
        var ring = Path()
        for k in 0 ..< 8 {
            let a = clock * 2 + Double(k) / 8 * 2 * .pi
            ring.addRect(CGRect(x: p.x + cos(a) * 13 - 1.25, y: p.y + sin(a) * 13 - 1.25, width: 2.5, height: 2.5))
        }
        context.fill(ring, with: .color(arcade.pow))
        context.fill(Path(CGRect(x: p.x - 4, y: p.y - 5, width: 3, height: 3)), with: .color(.white))
        if flash > 0 { context.fill(jewel, with: .color(.white.opacity(0.5))) }
    }
}
