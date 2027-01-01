import SwiftUI

// Kurage Rush's hits: what a shot, a beam or a body strikes, and what
// each takes from the thing it hits.
extension ArcadeGame {
    // MARK: Collisions

    func near(_ a: CGPoint, _ b: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> Bool {
        abs(a.x - b.x) < dx && abs(a.y - b.y) < dy
    }

    func pop(_ p: CGPoint, _ color: Color, big: Bool = false) {
        bursts.append(Burst(p: p, age: 0, life: big ? 0.7 : 0.4, color: color, reach: big ? 30 : 14))
    }

    /// Haptics are for the player; the idle round behind your journal is quiet.
    func buzz(_ success: Bool = false) {
        guard !idle else { return }
        if success { PlatformHaptics.success() } else { PlatformHaptics.impact() }
    }

    /// An alien shot down: its points, its burst, and a splitter's two halves
    /// going on without it.
    func kill(_ alien: ArcadeAlien, at p: CGPoint, tint: Int) {
        if !idle {
            // A spinner dies in a ring of bullets; with `revenge` everything
            // throws a little spread at you as it goes.
            if alien == .spinner {
                for k in 0 ..< 8 {
                    let a = Double(k) / 8 * 2 * .pi
                    bombs.append(Bomb(p: p, v: CGVector(dx: cos(a) * 110, dy: sin(a) * 110), orb: true, tint: 1))
                }
            }
            if tuning.revenge {
                let aim = atan2(ship.y - p.y, ship.x - p.x)
                for spread in [-0.2, 0.0, 0.2] {
                    bombs.append(Bomb(p: p, v: CGVector(dx: cos(aim + spread) * 170, dy: sin(aim + spread) * 170), orb: true, kind: .rice, tint: 5))
                }
            }
        }
        award(alien.points - (alien == .plain ? tint * 5 : 0), at: p)
        pop(p, alien == .shielded ? arcade.star : ArcadeDraw.invaderTint(arcade, row: tint))
        guard alien == .splitter else { return }
        for (k, side) in [CGFloat(-1), 1].enumerated() {
            var mini = Diver(p: CGPoint(x: p.x + side * 5, y: p.y), v: CGVector(dx: side * 140, dy: -40), col: -1, row: k == 0 ? 0 : 2, age: 0.7, side: side, alien: .mini)
            mini.hp = 1
            mini.dodges = rng.unit() < 0.55
            divers.append(mini)
        }
    }

    // MARK: Damage

    // One function per kind of target, shared by the guns and the laser.

    func damageBoss(at p: CGPoint) {
        guard var b = boss, b.dyingAt == nil else { return }
        // Capped: the card holds until enough of its time has passed.
        guard b.hp - 1 >= b.book.floor(of: b.maxHP, at: clock) else {
            armored(p)
            return
        }
        b.hp -= 1
        b.flash = 0.06
        gain(10)
        pop(p, arcade.star)
        if b.hp <= 0 { endCard(&b, beaten: true) }
        boss = b
    }

    func damageMember(_ m: Int, at p: CGPoint) {
        formation.members[m].hp -= 1
        if formation.members[m].hp > 0 {
            pop(p, arcade.star)
        } else {
            formation.members[m].alive = false
            kill(formation.members[m].alien, at: formation.center(m), tint: formation.members[m].tint)
        }
    }

    func damageDiver(_ d: Int, at p: CGPoint) {
        divers[d].hp -= 1
        guard divers[d].hp <= 0 else { pop(p, arcade.star); return }
        let gone = divers.remove(at: d)
        if gone.col >= 0 { formation.members[gone.col].alive = false }
        // Diving is worth more than sitting still.
        gain(20)
        kill(gone.alien, at: gone.p, tint: gone.row)
        if bossOut, rng.unit() < 0.25 {
            pows.append(Pow(p: gone.p, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
    }

    func damageJelly(_ j: Int, at p: CGPoint) {
        brood[j].hp -= 1
        brood[j].flash = 0.06
        pop(p, arcade.star)
        guard brood[j].hp <= 0 else { return }
        let gone = brood.remove(at: j)
        award(gone.kind.points, at: gone.p)
        bursts.append(Burst(p: gone.p, age: 0, life: 0.5, color: gone.kind == .pip ? BroodPalette.pink : BroodPalette.rim, reach: 20))
        // The two-hit ones pay: a lantern often, a saucer always.
        if gone.kind == .saucer || (gone.kind == .lantern && rng.unit() < 0.5) {
            pows.append(Pow(p: gone.p, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
    }

    func damageMothership(at p: CGPoint) {
        guard var m = mothership else { return }
        m.hp -= 1
        m.flash = 0.08
        pop(p, arcade.star)
        guard m.hp <= 0 else { mothership = m; return }
        award(300, at: m.p)
        for (color, reach, life) in [(arcade.pow, 22.0, 0.5), (arcade.star, 40.0, 0.7)] {
            bursts.append(Burst(p: m.p, age: 0, life: life, color: color, reach: reach))
        }
        pows.append(Pow(p: m.p, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        mothership = nil
        nextMothershipAt = clock + 16 + rng.unit() * 8
    }

    func damageRaider(_ k: Int) {
        guard var r = raid, r.alive[k] else { return }
        let (p, _) = raiderPosition(r, k)
        r.alive[k] = false
        award(100, at: p)
        pop(p, arcade.raider)
        // The whole raid down: a POW where the last one fell.
        if !r.alive.contains(true) {
            gain(500)
            pows.append(Pow(p: p, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
        raid = r
    }

    /// A hit on the fruit. Hebi's boss fruit takes three, and pays for each;
    /// the one that finishes any fruit is the egg.
    func hitFruit(_ f: ArcadeSnake.Cell) {
        guard snake.hitsLeft > 1 else { burstFruit(f); return }
        snake.hitsLeft -= 1
        let at = ArcadeSnake.center(f), fruit = snake.kind
        gain(fruit.points)
        float("+\(fruit.points)", at: at, color: fruit.color(arcade))
        pop(at, fruit.color(arcade), big: true)
        buzz()
    }

    /// A battle's snake, shot: in the head it dies and pays; anywhere else
    /// its body just takes the shot.
    func strikeRival(_ p: CGPoint) -> Bool {
        let cell = ArcadeSnake.cell
        let at: ArcadeSnake.Cell = (Int(p.x / cell), Int(p.y / cell))
        guard let i = rivals.firstIndex(where: { $0.body.contains { $0 == at } }) else { return false }
        guard rivals[i].body[0] == at else { return true }
        killRival(i)
        return true
    }

    func killRival(_ i: Int) {
        let gone = rivals.remove(at: i)
        award(ArcadeRival.points, at: gone.head)
        for c in gone.body { pop(ArcadeSnake.center(c), arcade.star) }
    }

    /// The fruit is the player's egg: in the idle round, shots pass it by,
    /// and so they do while a new one ripens.
    var fruitTarget: ArcadeSnake.Cell? {
        idle || hunting || clock - foodAt < ArcadeRules.ripen ? nil : snake.food
    }

    /// What a bullet hit: an enemy (a piercing shot goes on), something else
    /// that stops it (a wall, Bitjelly, a capsule, the fruit), or nothing.
    enum Hit { case none, enemy, stop }

    /// One bullet, one target: the first thing it touches. A maze's wall
    /// stops it before anything behind.
    func strike(_ p: CGPoint) -> Hit {
        if !wallKeys.isEmpty || !rivals.isEmpty {
            // A shot covers more than a cell in one slow step, so where it
            // was half a step ago is tried too: it must not skip a wall.
            for back in [ArcadeRules.shotSpeed / 60, 0] {
                let q = CGPoint(x: p.x, y: p.y + back)
                if wallKeys.contains(ArcadeMaze.key((Int(q.x / ArcadeSnake.cell), Int(q.y / ArcadeSnake.cell)))) { return .stop }
                if strikeRival(q) { return .stop }
            }
        }
        if bossHit(p) { damageBoss(at: p); return .stop }
        if ufo != nil, damageUFO(at: p) { return .stop }
        if let d = dragon {
            if d.pearlHit(p) {
                damageDragon(at: p)
                return .stop
            }
            // His scales turn a shot aside.
            if d.bodyHit(p) {
                pop(p, arcade.star)
                return .stop
            }
        }
        if let h = hydra {
            if let i = h.head(at: p) {
                damageHydra(head: i, at: p)
                return .stop
            }
            if h.bodyHit(p) {
                pop(p, arcade.star)
                return .stop
            }
        }
        if let m = formation.firstPresent(where: { near(p, formation.center($0), 9, 8) }) { damageMember(m, at: p); return .enemy }
        if let d = divers.firstIndex(where: { near(p, $0.p, 10, 9) }) { damageDiver(d, at: p); return .enemy }
        if let j = brood.firstIndex(where: { near(p, $0.p, $0.kind.reach.width, $0.kind.reach.height) }) { damageJelly(j, at: p); return .enemy }
        if let m = mothership, near(p, m.p, 17, 8) { damageMothership(at: p); return .enemy }
        if let r = raid, let k = (0 ..< 5).first(where: { r.alive[$0] && near(p, raiderPosition(r, $0).0, 10, 8) }) { damageRaider(k); return .enemy }
        // A shot turns a capsule into the next power-up, one step per quarter
        // second, so a stream of fire does not spin it past what you wanted.
        if let i = pows.firstIndex(where: { $0.kind != .charm && near(p, $0.p, 11, 8) }) {
            if clock - pows[i].changedAt > 0.25 {
                pows[i].kind = pows[i].kind.next
                pows[i].changedAt = clock
                pop(pows[i].p, arcade.pow)
            }
            return .stop
        }
        if let f = fruitTarget, near(p, ArcadeSnake.center(f), 7, 7) { hitFruit(f); return .stop }
        return .none
    }

    /// The laser's tick: everything under any beam, all at once. A target
    /// under two beams still takes one hit a tick, so the wingmen's beams
    /// cover ground rather than melting Bitjelly three times as fast.
    func burnColumn() {
        let beams = guns, reach = beamReach
        func beam(over p: CGPoint, _ half: CGFloat) -> CGPoint? {
            beams.first { abs(p.x - $0.x) < half + reach && p.y < $0.y }
        }
        func inColumn(_ p: CGPoint, _ half: CGFloat) -> Bool { beam(over: p, half) != nil }
        if let b = boss, let x = beam(over: b.p, 27 * ArcadeBoss.scale)?.x { damageBoss(at: CGPoint(x: x, y: b.p.y + 30)) }
        if let u = ufo, let x = beam(over: u.p, ArcadeUFO.halfWidth)?.x { _ = damageUFO(at: CGPoint(x: x, y: u.p.y + 4)) }
        if let d = dragon, beam(over: d.pearl, ArcadeDragon.pearlRadius) != nil { damageDragon(at: d.pearl) }
        // Orochi: the lowest head under a beam takes it.
        if let h = hydra {
            var lowest: Int?
            for i in h.living where beam(over: h.necks[i].p, ArcadeHydra.headRadius) != nil {
                if lowest.map({ h.necks[i].p.y > h.necks[$0].p.y }) ?? true { lowest = i }
            }
            if let lowest { damageHydra(head: lowest, at: h.necks[lowest].p) }
        }
        for m in formation.members.indices where formation.members[m].present && inColumn(formation.center(m), 9) { damageMember(m, at: formation.center(m)) }
        for d in divers.indices.reversed() where inColumn(divers[d].p, 10) { damageDiver(d, at: divers[d].p) }
        for j in brood.indices.reversed() where inColumn(brood[j].p, brood[j].kind.reach.width) { damageJelly(j, at: brood[j].p) }
        if let m = mothership, inColumn(m.p, 17) { damageMothership(at: m.p) }
        if let r = raid { for k in 0 ..< 5 where r.alive[k] && inColumn(raiderPosition(r, k).0, 10) { damageRaider(k) } }
        for i in rivals.indices.reversed() where inColumn(rivals[i].head, 6) { killRival(i) }
        if let f = fruitTarget, inColumn(ArcadeSnake.center(f), 7) { hitFruit(f) }
    }

    /// Bitjelly's bell, for hits: its sprite is 14 cells by 9 at 3.9 units.
    func bossHit(_ p: CGPoint, pad: CGFloat = 0) -> Bool {
        guard let b = boss, b.dyingAt == nil else { return false }
        return near(p, CGPoint(x: b.p.x, y: b.p.y - 2), 27 * ArcadeBoss.scale + pad, 18 * ArcadeBoss.scale + pad)
    }

    /// Everything that can run into the ship. Touhou's rule holds for all of
    /// it, not only bullets: only the ship's core is hit (its half-size, 3,
    /// added to each enemy's own), and the wingmen are taken only by a
    /// saucer's beam. A ghost is through all of it: none of this happens, and
    /// nothing it passes is spent on it.
    func collideShip() {
        guard !ghost else { return }
        let head = snake.head
        if let d = divers.firstIndex(where: { near($0.p, ship, 11, 9) }) {
            pop(divers[d].p, ArcadeDraw.invaderTint(arcade, row: divers[d].row))
            let gone = divers.remove(at: d)
            if gone.col >= 0 { formation.members[gone.col].alive = false }
            hurt(by: .diver)
        }
        if let j = brood.firstIndex(where: { $0.kind != .saucer && near($0.p, ship, $0.kind.reach.width + 1, $0.kind.reach.height + 1) }) {
            pop(brood[j].p, BroodPalette.rim)
            brood.remove(at: j)
            hurt(by: .brood)
        }
        if let r = raid, (0 ..< 5).contains(where: { r.alive[$0] && near(raiderPosition(r, $0).0, ship, 10, 8) }) {
            hurt(by: .raider)
        }
        if hunting, !charmed, !snakeAway, near(head, ship, 8, 8) {
            hurt(by: .snake)
        }
        // A battle's snakes are in your way, all of each one: Hebi's rule.
        if rivals.contains(where: { $0.body.contains { near(ArcadeSnake.center($0), ship, 8, 8) } }) {
            hurt(by: .rival)
        }
        if bossHit(ship, pad: -10) {
            hurt(by: .bitjelly)
        }
        if let u = ufo {
            // Its hull, and a burning curtain column.
            if u.hits(ship, pad: -6) { hurt(by: .abductorHull) }
            if let c = u.curtain, c.firing(at: clock), ship.y > u.p.y, c.columns.contains(where: { abs($0 - ship.x) < 9 }) { hurt(by: .curtain) }
        }
        if let d = dragon, d.pearlHit(ship, pad: -6) || d.bodyHit(ship, pad: -6) {
            hurt(by: .ryujinCoils)
        }
        if let h = hydra {
            if h.head(at: ship, pad: -6) != nil || h.bodyHit(ship, pad: -6) { hurt(by: .orochiJaws) }
            if h.breathHits(ship, clock: clock) { hurt(by: .orochiBreath) }
        }
    }

    func loseWingman(at index: Int) {
        pop(wingmanSpots[index], arcade.star)
        if shields > 0 {
            shields -= 1
            return
        }
        wingmen -= 1
        buzz()
    }
}
