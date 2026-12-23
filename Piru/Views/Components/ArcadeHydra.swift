import SwiftUI

// Orochi: the last boss of the Rush, Yamata no Orochi, the
// eight-headed serpent. Its mossy body sits across the top of the sky, and
// eight heads hang from it on long necks, each one a target and each with
// its own attack. When a card ends, the heads that took the most damage are
// cut off, so the fight thins from eight heads to two. The body's scales
// turn shots aside; the body and the heads hurt to touch, and a head may
// lunge at you after its eyes flare. Fought in five cards (see
// `Spellbook.orochi`):
//
// 0. The heads take turns: aimed kunai, rings, falling fans. Now and then
//    one lunges.
// 1. Serpent Sign 「Eight Valleys, Eight Hills」: every head rings at once,
//    and the rings cross into a lattice.
// 2. The same as the first, faster, with more lunging.
// 3. Sake Sign 「Eight Vats of Sake」: drunk, the heads reel and spray
//    curling sake.
// 4. 「Kusanagi」: the sword in its tail. Walls of blades slash across the
//    sky, each with one gap, shown a moment before; the last heads fan at you.
//
// Like the Abductor this is only the serpent; the round feeds it time and
// hits and takes its bullets as they are fired.

nonisolated struct ArcadeHydra: Sendable {
    /// Some of the eight heads, as bits: which are alive, which are free to
    /// act. A step asks several times, and a set of bits costs nothing.
    struct Heads: Sequence, Sendable {
        var mask: UInt8 = 0

        var count: Int { mask.nonzeroBitCount }
        var isEmpty: Bool { mask == 0 }

        /// The `n`th head in the set, lowest first.
        subscript(n: Int) -> Int {
            var mask = mask
            for _ in 0 ..< n { mask &= mask - 1 }
            return mask.trailingZeroBitCount
        }

        struct Iterator: IteratorProtocol {
            var mask: UInt8

            mutating func next() -> Int? {
                guard mask != 0 else { return nil }
                defer { mask &= mask - 1 }
                return mask.trailingZeroBitCount
            }
        }

        func makeIterator() -> Iterator {
            Iterator(mask: mask)
        }
    }

    struct Head: Sendable {
        let index: Int
        var p = CGPoint.zero
        /// Which way it faces, for drawing and for where it fires.
        var facing = Double.pi / 2
        var wounds = 0
        var severedAt: Double?
        var fall = CGVector.zero
        var lungeAt: Double?
        var lungeTo = CGPoint.zero
        var flash = 0.0
        /// Its jaws stay open until then (it just spat).
        var openUntil = -9.0
        /// Its breath: when it began charging, and where it aims.
        var breathAt: Double?
        var breathAngle = 0.0

        var alive: Bool { severedAt == nil }
    }

    /// Heads left in each card.
    static let heads = [8, 6, 5, 4, 2]
    static let headRadius: CGFloat = 17
    /// A lunge: its eyes flare, then it strikes, holds, and draws back.
    static let lungeWarn = 0.6, lungeStrike = 0.25, lungeHold = 0.2, lungeBack = 0.6
    /// Its breath: jaws open and a glow building while a line shows the aim,
    /// then a beam down that line.
    static let breathCharge = 0.9, breathBurn = 0.7

    var body: CGPoint
    var necks: [Head]
    var hp: Int
    var maxHP: Int
    let start: Double
    var book: Spellbook
    var flash = 0.0
    var dyingAt: Double?
    var furious = false
    var firedAt = 0.0
    var turn = 0
    var lungedAt = 0.0
    var breathedAt = 0.0
    var ringAt = 0.0
    var rings = 0
    var fannedAt = 0.0
    /// 「Kusanagi」's next wall: where it will travel, the gap along it, and
    /// when it was shown.
    var slash: (angle: Double, gap: Double, shownAt: Double)?
    var slashedAt = 0.0

    init(width: CGFloat, top: CGFloat, hp total: Int, clock: Double) {
        body = CGPoint(x: width / 2, y: top - 120)
        necks = (0 ..< 8).map { Head(index: $0) }
        book = .orochi(total: total, clock: clock)
        hp = book.hp(0)
        maxHP = hp
        start = clock
        for i in necks.indices { necks[i].p = base(i) }
    }

    private var card: Int { book.index }

    /// Where a neck leaves the body.
    func base(_ i: Int) -> CGPoint {
        CGPoint(x: body.x + (CGFloat(i) - 3.5) * 12, y: body.y + 14)
    }

    /// Where a head hangs when it isn't lunging: fanned out below the body,
    /// long and short necks in turn, swaying (reeling, when drunk).
    private func rest(_ i: Int, clock: Double) -> CGPoint {
        let drunk = card == 3
        let sway = sin(clock * (drunk ? 2.2 : 1.3) + Double(i) * 1.7) * (drunk ? 0.3 : 0.1)
        let a = .pi / 2 + (Double(i) - 3.5) * 0.36 + sway
        let reach: CGFloat = (i.isMultiple(of: 2) ? 92 : 132) + CGFloat(sin(clock * 0.9 + Double(i))) * 6
        let b = base(i)
        return CGPoint(x: b.x + cos(a) * reach, y: b.y + sin(a) * reach)
    }

    var living: Heads {
        var heads = Heads()
        for i in necks.indices where necks[i].alive { heads.mask |= 1 << UInt8(i) }
        return heads
    }

    // MARK: Moving and firing

    /// One step. What it fires goes straight into `bullets`, the round's own.
    mutating func step(_ dt: Double, clock: Double, ship: CGPoint, size: CGSize, top: CGFloat, density: Double, rng: inout SeededRNG, into bullets: inout [ArcadeBomb]) {
        flash = max(0, flash - dt)
        let t = clock - start
        // It rises into view over three seconds, then drifts a little side to side.
        let settle = CGFloat(min(1, t / 3))
        body = CGPoint(x: size.width / 2 + CGFloat(sin(t * 0.4)) * 24, y: top - 120 + (120 + 56) * settle)
        for i in necks.indices {
            necks[i].flash = max(0, necks[i].flash - dt)
            if !necks[i].alive {
                // A cut head tumbles away.
                necks[i].fall.dy += 420 * dt
                necks[i].p.x += necks[i].fall.dx * dt
                necks[i].p.y += necks[i].fall.dy * dt
                necks[i].facing += dt * 7
                continue
            }
            if let at = necks[i].breathAt, clock - at > Self.breathCharge + Self.breathBurn {
                necks[i].breathAt = nil
            }
            let r = rest(i, clock: clock)
            var p = r
            if let at = necks[i].lungeAt {
                let s = clock - at, to = necks[i].lungeTo
                let away = atan2(to.y - r.y, to.x - r.x)
                if s < Self.lungeWarn {
                    // Drawing back to strike.
                    let k = CGFloat(s / Self.lungeWarn) * 14
                    p = CGPoint(x: r.x - cos(away) * k, y: r.y - sin(away) * k)
                } else {
                    let u: Double = switch s - Self.lungeWarn {
                    case ..<Self.lungeStrike: (s - Self.lungeWarn) / Self.lungeStrike
                    case ..<(Self.lungeStrike + Self.lungeHold): 1
                    default: max(0, 1 - (s - Self.lungeWarn - Self.lungeStrike - Self.lungeHold) / Self.lungeBack)
                    }
                    p = CGPoint(x: r.x + (to.x - r.x) * u, y: r.y + (to.y - r.y) * u)
                    if s > Self.lungeWarn + Self.lungeStrike + Self.lungeHold + Self.lungeBack { necks[i].lungeAt = nil }
                }
                necks[i].facing = away
            } else {
                let b = base(i)
                necks[i].facing = atan2(p.y - b.y, p.x - b.x)
            }
            necks[i].p = p
        }
        guard dyingAt == nil, t > 3 else { return }

        func bullet(_ from: CGPoint, _ a: Double, _ v: Double, _ kind: BulletKind = .orb, tint: Int, curl: Double = 0) {
            bullets.append(ArcadeBomb(p: from, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint, curl: curl))
        }
        func mouth(_ h: Head) -> CGPoint { Self.mouth(of: h) }
        // Heads that are free to act: alive, not lunging, not breathing.
        var idle = Heads()
        for i in necks.indices where necks[i].alive && necks[i].lungeAt == nil && necks[i].breathAt == nil { idle.mask |= 1 << UInt8(i) }
        /// Now and then a head opens its jaws and breathes a beam at where you are.
        func breathe(every seconds: Double) {
            guard clock - breathedAt > seconds, !idle.isEmpty else { return }
            breathedAt = clock
            let i = idle[Int(rng.next() % UInt64(idle.count))]
            let from = mouth(necks[i])
            necks[i].breathAt = clock
            necks[i].breathAngle = atan2(ship.y - from.y, ship.x - from.x)
        }
        func lunge(every seconds: Double) {
            guard clock - lungedAt > seconds, !idle.isEmpty else { return }
            lungedAt = clock
            let i = idle[Int(rng.next() % UInt64(idle.count))]
            // It strikes at where you are now, as far as its neck allows.
            let b = base(i), d = hypot(ship.x - b.x, ship.y - b.y), reach = min(d, 300)
            let a = atan2(ship.y - b.y, ship.x - b.x)
            necks[i].lungeAt = clock
            necks[i].lungeTo = CGPoint(x: b.x + cos(a) * reach, y: b.y + sin(a) * reach)
        }
        /// A head's own attack: by which head it is.
        func attack(_ i: Int) {
            necks[i].openUntil = clock + 0.35
            let h = necks[i], from = mouth(h)
            let aim = atan2(ship.y - from.y, ship.x - from.x)
            switch i % 3 {
            case 0:
                for w in -1 ... 1 {
                    bullet(from, aim + Double(w) * 0.16, 200, .kunai, tint: 3)
                }
            case 1:
                let n = Int(10 * density)
                for k in 0 ..< n {
                    bullet(from, Double(k) / Double(n) * 2 * .pi + t, 85, tint: 4)
                }
            default:
                for w in -2 ... 2 {
                    bullet(from, h.facing + Double(w) * 0.22, 130, .rice, tint: 0)
                }
            }
        }

        switch card {
        case 0, 2:
            if clock - firedAt > (card == 0 ? 0.42 : 0.3) / density, !idle.isEmpty {
                firedAt = clock
                turn += 1
                attack(idle[turn % idle.count])
            }
            lunge(every: card == 0 ? 4 : 2.6)
            breathe(every: card == 0 ? 3.6 : 2.4)
        case 1:
            // 「Eight Valleys, Eight Hills」: every head rings at once.
            if clock - ringAt > 1.25 / density {
                ringAt = clock
                rings += 1
                let n = 9
                for i in living {
                    necks[i].openUntil = clock + 0.35
                    let offset = (i.isMultiple(of: 2) ? 0 : .pi / Double(n)) + Double(rings) * 0.1
                    for k in 0 ..< n {
                        bullet(mouth(necks[i]), Double(k) / Double(n) * 2 * .pi + offset, 70, .rice, tint: i.isMultiple(of: 2) ? 4 : 0)
                    }
                }
            }
        case 3:
            // 「Eight Vats of Sake」: each spray leans off to one side and
            // curls back through where you are, so the arcs sweep across
            // you from both sides in turn; and a drunken hiccup now and then.
            if clock - firedAt > 0.12 / density, !idle.isEmpty {
                firedAt = clock
                turn += 1
                let i = idle[turn % idle.count]
                necks[i].openUntil = clock + 0.3
                let from = mouth(necks[i])
                let aim = atan2(ship.y - from.y, ship.x - from.x)
                let lean = (turn / idle.count).isMultiple(of: 2) ? 1.0 : -1.0
                for w in -1 ... 1 {
                    bullet(from, aim + Double(w) * 0.2 - lean * 0.6, 125, tint: 2, curl: lean * 0.3)
                }
            }
            if clock - ringAt > 1.6 / density, !idle.isEmpty {
                ringAt = clock
                rings += 1
                let from = mouth(necks[idle[rings % idle.count]])
                let n = Int(14 * density)
                for k in 0 ..< n {
                    bullet(from, Double(k) / Double(n) * 2 * .pi + Double(rings) * 0.3, 65, tint: 5)
                }
            }
            lunge(every: 3.5)
        default:
            // 「Kusanagi」: a wall of blades, shown first, with one gap.
            if slash == nil, clock - slashedAt > 2.6 {
                slash = (.pi / 2 + (rng.unit() - 0.5) * 0.8, (rng.unit() - 0.5) * 240, clock)
            }
            if let s = slash, clock - s.shownAt > 0.8 {
                slash = nil
                slashedAt = clock
                let from = CGPoint(x: body.x, y: body.y + 40)
                let along = CGVector(dx: -sin(s.angle), dy: cos(s.angle))
                for d in stride(from: -460.0, through: 460, by: 13) where abs(d - s.gap) > 30 {
                    let q = CGPoint(x: from.x + along.dx * d, y: from.y + along.dy * d)
                    guard q.x > -20, q.x < size.width + 20, q.y > -40 else { continue }
                    bullet(q, s.angle, 125, .kunai, tint: 5)
                }
            }
            if clock - fannedAt > 1.1 / density {
                fannedAt = clock
                for i in idle {
                    necks[i].openUntil = clock + 0.35
                    let from = mouth(necks[i]), aim = atan2(ship.y - from.y, ship.x - from.x)
                    for w in -2 ... 2 {
                        bullet(from, aim + Double(w) * 0.15, 190, .kunai, tint: 3)
                    }
                }
            }
            lunge(every: 3)
            breathe(every: 3.2)
        }
    }

    /// A card is over: cut off the heads that took the most, down to the
    /// next card's count.
    mutating func sever(forCard next: Int, clock: Double) -> [CGPoint] {
        let keep = next < Self.heads.count ? Self.heads[next] : 0
        let order = Array(living).sorted { (necks[$0].wounds, -$0) > (necks[$1].wounds, -$1) }
        var cut: [CGPoint] = []
        for i in order.prefix(max(0, order.count - keep)) {
            necks[i].severedAt = clock
            necks[i].lungeAt = nil
            necks[i].breathAt = nil
            necks[i].fall = CGVector(dx: (necks[i].p.x - body.x) * 0.8, dy: -90)
            cut.append(necks[i].p)
        }
        for i in necks.indices {
            necks[i].wounds = 0
            necks[i].breathAt = nil
        }
        return cut
    }

    static func mouth(of h: Head) -> CGPoint {
        CGPoint(x: h.p.x + cos(h.facing) * 16, y: h.p.y + sin(h.facing) * 16)
    }

    /// Every breath being charged or burning: where it starts, which way it
    /// goes, and whether it burns yet.
    func breaths(at clock: Double) -> [(from: CGPoint, angle: Double, burning: Bool, charge: Double)] {
        guard dyingAt == nil else { return [] }
        return necks.compactMap { h in
            guard h.alive, let at = h.breathAt else { return nil }
            let s = clock - at
            return (Self.mouth(of: h), h.breathAngle, s >= Self.breathCharge, min(1, s / Self.breathCharge))
        }
    }

    /// A burning breath crosses `q`.
    func breathHits(_ q: CGPoint, clock: Double, pad: CGFloat = 0) -> Bool {
        guard dyingAt == nil else { return false }
        return necks.contains { h in
            guard h.alive, let at = h.breathAt, clock - at >= Self.breathCharge else { return false }
            let from = Self.mouth(of: h)
            let dx = q.x - from.x, dy = q.y - from.y
            let along = dx * cos(h.breathAngle) + dy * sin(h.breathAngle)
            let across = abs(-dx * sin(h.breathAngle) + dy * cos(h.breathAngle))
            return along > 0 && across < 6 + pad
        }
    }

    /// Stops every breath (a bomb, or a card ending).
    mutating func swallowBreaths() {
        for i in necks.indices { necks[i].breathAt = nil }
    }

    // MARK: Being hit

    /// The living head at `q`, if any.
    func head(at q: CGPoint, pad: CGFloat = 0) -> Int? {
        guard dyingAt == nil else { return nil }
        return necks.indices.first { necks[$0].alive && hypot(q.x - necks[$0].p.x, q.y - necks[$0].p.y) < Self.headRadius + pad }
    }

    /// The armored body: a shot that lands here is turned aside.
    func bodyHit(_ q: CGPoint, pad: CGFloat = 0) -> Bool {
        let dx = (q.x - body.x) / (54 + pad), dy = (q.y - (body.y + 2)) / (20 + pad)
        return dyingAt == nil && dx * dx + dy * dy < 1
    }
}

// MARK: - Drawing

private nonisolated enum HydraArt {
    static let pixel: CGFloat = 3
    /// The body: moss and cypress on its back, a belly red with blood.
    static let body = ArcadeSprite.art([
        "..............V......V..............",
        ".......V.....VVV....VVV.....V.......",
        "......VVV.DDDDDDDDDDDDDDDD.VVV......",
        ".......DDDHHHHDHHHHHHHHHHDDDD.......",
        ".....DDHHGHHDHHGHHHHHGHDHHHGHDD.....",
        "....DHHHHHDHHHHHHHHHHDHHHHHHHHHD....",
        "...DHHHHDGHHHHHGHHHDHGHHHHHGHHDHD...",
        "..DHHHDHHHHHHHHHHDHHHHHHHHHHDHHHHD..",
        ".DRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRD.",
        ".DRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRD.",
        "DRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRD",
        "DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD",
    ], pixel: pixel)
    /// A head, looking down at you: horns sweeping out, a scaled crown,
    /// eyes under slanting brows, fangs and a forked tongue.
    static let head = ArcadeSprite.art([
        "GG...............GG",
        ".GG.............GG.",
        "..GG..MMMMMMM..GG..",
        "...GGMHHHHHHHMGG...",
        "..MHHHHLHHHLHHHHM..",
        ".MHHHLHHHLHHHLHHHM.",
        "MHMMHHHHHHHHHHHMMHM",
        "MHHEMMHHHLHHHMMEHHM",
        "MHHEEEMHHHHHMEEEHHM",
        ".MHHEKEHHHHHEKEHHM.",
        ".MHHHHHHHLHHHHHHHM.",
        "..MHHHHHHHHHHHHHM..",
        "..MHHHHHHLHHHHHHM..",
        "...MHHHHHHHHHHHM...",
        "...MWHHHKHKHHHWM...",
        "...MWRRRRRRRRRWM...",
        "....WRRRRRRRRRW....",
        "....WRRRRTRRRRW....",
        ".....MRRRTRRRM.....",
        "......MWRTRWM......",
        ".......MMTMM.......",
        "........T.T........",
    ], pixel: 2.2)
    /// The same with its jaws shut, two fangs over the lip.
    static let headShut = ArcadeSprite.art([
        "GG...............GG",
        ".GG.............GG.",
        "..GG..MMMMMMM..GG..",
        "...GGMHHHHHHHMGG...",
        "..MHHHHLHHHLHHHHM..",
        ".MHHHLHHHLHHHLHHHM.",
        "MHMMHHHHHHHHHHHMMHM",
        "MHHEMMHHHLHHHMMEHHM",
        "MHHEEEMHHHHHMEEEHHM",
        ".MHHEKEHHHHHEKEHHM.",
        ".MHHHHHHHLHHHHHHHM.",
        "..MHHHHHHHHHHHHHM..",
        "..MHHHHHHLHHHHHHM..",
        "...MHHHHHHHHHHHM...",
        "...MHHHHKHKHHHHM...",
        "...MHHHHHHHHHHHM...",
        "....MHHHHHHHHHM....",
        "....MDDDDDDDDDM....",
        ".....MWHHHHHWM.....",
        "......MHHHHHM......",
        ".......MMMMM.......",
        "...................",
    ], pixel: 2.2)
}

nonisolated extension ArcadeHydra {
    func draw(in context: inout GraphicsContext, arcade: SkinArcade, clock: Double) {
        let fury = furious && dyingAt == nil
        // Fury keeps its colors: it shows in white-hot eyes and a redder glow.
        let hide = arcade.invader.mix(with: .black, by: 0.25)
        let dark = hide.mix(with: .black, by: 0.4)
        let palette: [Character: Color] = [
            "H": hide, "D": dark, "G": arcade.pow, "R": arcade.raider.mix(with: .black, by: 0.2),
            "V": arcade.invader.mix(with: .black, by: 0.5), "E": fury ? arcade.star : arcade.raider, "W": arcade.star,
            "L": hide.mix(with: .white, by: 0.35), "M": hide.mix(with: .black, by: 0.6), "K": .black, "T": arcade.raider,
        ]
        let fading = dyingAt.map { min(1, (clock - $0) / 2) } ?? 0
        // Dying, it sinks back up out of the sky.
        let lift = CGFloat(fading) * 140
        context.drawLayer { layer in
            layer.translateBy(x: 0, y: -lift)
            layer.opacity = 1 - fading * 0.6
            // A dark red glow behind it.
            let r: CGFloat = 90
            layer.fill(
                Path(ellipseIn: CGRect(x: body.x - r, y: body.y - r * 0.6, width: r * 2, height: r * 1.4)),
                with: .radialGradient(Gradient(colors: [arcade.raider.opacity(fury ? 0.55 : 0.25), arcade.raider.opacity(0)]), center: body, startRadius: 0, endRadius: r),
            )
            // The necks, as pixel links from the body to each head: behind the heads.
            var edges = Path()
            var links: [(CGRect, Bool)] = []
            for i in necks.indices {
                let h = necks[i], b = base(i)
                let end = h.alive ? h.p : CGPoint(x: b.x, y: b.y + 16)
                // Fanned straight out from the body, with a slow snaking S.
                let length = hypot(end.x - b.x, end.y - b.y), wiggle = CGFloat(sin(clock * 1.7 + Double(i) * 2)) * 14
                let bend = CGPoint(x: (b.x + end.x) / 2 - (end.y - b.y) / max(1, length) * wiggle, y: (b.y + end.y) / 2 + (end.x - b.x) / max(1, length) * wiggle)
                // A link every three points, so the neck reads as one scaly
                // rope, banded two links light, two dark.
                let count = max(3, Int(length / 3))
                for k in 0 ..< count {
                    let u = CGFloat(k) / CGFloat(count - 1)
                    let x = (1 - u) * (1 - u) * b.x + 2 * (1 - u) * u * bend.x + u * u * end.x
                    let y = (1 - u) * (1 - u) * b.y + 2 * (1 - u) * u * bend.y + u * u * end.y
                    let s = (11 - 4 * u).rounded()
                    let cell = CGRect(x: (x - s / 2).rounded(), y: (y - s / 2).rounded(), width: s, height: s)
                    edges.addRect(cell)
                    links.append((cell, (k / 2).isMultiple(of: 2)))
                }
            }
            layer.stroke(edges, with: .color(ArcadeDraw.outline), lineWidth: 2)
            layer.fill(Path { p in for (c, lit) in links where lit { p.addRect(c) } }, with: .color(hide))
            layer.fill(Path { p in for (c, lit) in links where !lit { p.addRect(c) } }, with: .color(dark))
            // A cut neck bleeds at the stump.
            for i in necks.indices where !necks[i].alive {
                let b = base(i)
                layer.fill(Path(ellipseIn: CGRect(x: b.x - 4, y: b.y + 18, width: 8, height: 6)), with: .color(arcade.raider))
            }
            ArcadeDraw.pixelArt(HydraArt.body, at: body, palette: palette, flash: flash > 0, in: &layer)
            // Kusanagi: the sword's light breaks through its back.
            if card == 4, dyingAt == nil {
                let glint = 0.5 + 0.5 * sin(clock * 5)
                var blade = Path()
                blade.move(to: CGPoint(x: body.x - 3, y: body.y - 8))
                blade.addLine(to: CGPoint(x: body.x, y: body.y - 34))
                blade.addLine(to: CGPoint(x: body.x + 3, y: body.y - 8))
                blade.closeSubpath()
                layer.fill(blade, with: .color(arcade.star.opacity(0.6 + 0.4 * glint)))
                layer.fill(Path(ellipseIn: CGRect(x: body.x - 26, y: body.y - 40, width: 52, height: 40)), with: .radialGradient(Gradient(colors: [arcade.star.opacity(0.3 * glint), .clear]), center: CGPoint(x: body.x, y: body.y - 20), startRadius: 0, endRadius: 26))
            }
            // Breath: while it charges, a glow in the jaws and a flickering line
            // where it will go; then the beam itself.
            for b in breaths(at: clock) {
                let end = CGPoint(x: b.from.x + cos(b.angle) * 1_000, y: b.from.y + sin(b.angle) * 1_000)
                var ray = Path()
                ray.move(to: b.from)
                ray.addLine(to: end)
                if b.burning {
                    layer.stroke(ray, with: .color(arcade.raider.opacity(0.3)), lineWidth: 16)
                    layer.stroke(ray, with: .color(arcade.raider), lineWidth: 8)
                    layer.stroke(ray, with: .color(arcade.star), lineWidth: 3)
                } else if Int(b.charge * 14).isMultiple(of: 2) {
                    layer.stroke(ray, with: .color(arcade.raider.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
                let g = 5 + 9 * b.charge
                layer.fill(Path(ellipseIn: CGRect(x: b.from.x - g, y: b.from.y - g, width: g * 2, height: g * 2)), with: .radialGradient(Gradient(colors: [arcade.star, arcade.raider.opacity(0.8), .clear]), center: b.from, startRadius: 0, endRadius: g))
            }
            // The heads, each turned the way it faces; eyes flare before a lunge.
            for h in necks where h.alive || (h.severedAt.map { clock - $0 < 1.4 } ?? false) {
                var colors = palette
                if let at = h.lungeAt, clock - at < Self.lungeWarn, Int((clock - at) * 12).isMultiple(of: 2) {
                    colors["E"] = arcade.star
                }
                if !h.alive { colors["E"] = dark }
                if h.lungeAt.map({ clock - $0 < Self.lungeWarn }) == true {
                    let g: CGFloat = 16
                    layer.fill(Path(ellipseIn: CGRect(x: h.p.x - g, y: h.p.y - g, width: g * 2, height: g * 2)), with: .radialGradient(Gradient(colors: [arcade.raider.opacity(0.5), .clear]), center: h.p, startRadius: 0, endRadius: g))
                }
                let open = !h.alive || clock < h.openUntil || h.lungeAt != nil || h.breathAt != nil
                ArcadeDraw.pixelArt(open ? HydraArt.head : HydraArt.headShut, at: h.p, rotation: .radians((h.facing - .pi / 2) * (h.alive ? 0.5 : 1)), palette: colors, flash: h.flash > 0, in: &layer)
            }
        }
        // 「Kusanagi」's warning: a flickering line where the next wall will
        // come from, with its gap left dark.
        if let s = slash, dyingAt == nil, Int((clock - s.shownAt) * 16).isMultiple(of: 2) {
            let from = CGPoint(x: body.x, y: body.y + 40)
            let along = CGVector(dx: -sin(s.angle), dy: cos(s.angle))
            var line = Path()
            for (a, b) in [(-460.0, s.gap - 30), (s.gap + 30, 460)] {
                line.move(to: CGPoint(x: from.x + along.dx * a, y: from.y + along.dy * a))
                line.addLine(to: CGPoint(x: from.x + along.dx * b, y: from.y + along.dy * b))
            }
            context.stroke(line, with: .color(arcade.star.opacity(0.55)), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
        }
    }
}
