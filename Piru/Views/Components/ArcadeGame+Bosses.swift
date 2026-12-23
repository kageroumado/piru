import SwiftUI

// The round's bosses: who comes on a boss wave, the spell cards each fights
// in, and what a hit on each does. The bosses themselves are values
// (`ArcadeBoss`, `ArcadeUFO`, `ArcadeDragon`, `ArcadeHydra`); the round feeds
// them time and hits.
extension ArcadeGame {
    // MARK: Bosses

    /// A boss wave begins: whoever's turn it is comes in, its five cards
    /// sharing out its health, with something to go into a long fight with.
    func arrive(_ kind: ArcadeBossKind) {
        func health(_ base: Int) -> Int { Int(Double(base + wave * 20) * tuning.bossHealth) }
        switch kind {
        case .bitjelly:
            let b = ArcadeBoss(p: CGPoint(x: size.width / 2, y: -80), total: health(600), start: clock, summonAt: clock + 4)
            cardRNG = SeededRNG(seed: b.book.seed(boss: 1, wave: wave))
            boss = b
        case .abductor:
            let u = ArcadeUFO(width: size.width, hp: health(1_100), clock: clock)
            cardRNG = SeededRNG(seed: u.book.seed(boss: 2, wave: wave))
            ufo = u
            callout = ("The Abductor!", clock)
        case .ryujin:
            let d = ArcadeDragon(width: size.width, top: formationTop, hp: health(1_200), clock: clock)
            cardRNG = SeededRNG(seed: d.book.seed(boss: 3, wave: wave))
            dragon = d
            callout = ("Ryūjin!", clock)
        case .orochi:
            let h = ArcadeHydra(width: size.width, top: formationTop, hp: health(1_400), clock: clock)
            cardRNG = SeededRNG(seed: h.book.seed(boss: 4, wave: wave))
            hydra = h
            callout = ("Orochi!", clock)
        }
        pows.append(Pow(p: CGPoint(x: ship.x, y: formationTop), kind: rng.unit() < 0.5 ? .wide : .wingmen, born: clock))
    }

    /// Come at a boss with everything (five-way and both wingmen) and it
    /// takes it personally. `at` is where the burst of its temper shows.
    func fury(was: Bool, at p: CGPoint, reach: CGFloat) -> Bool {
        let furious = !idle && wideLevel == 2 && wingmen == 2
        if furious, !was {
            bursts.append(Burst(p: p, age: 0, life: 0.8, color: arcade.raider, reach: reach))
            buzz()
        }
        return furious
    }

    /// A fallen boss leaves two capsules where it was.
    func spoils(at p: CGPoint, apart: CGFloat) {
        for dx in [-apart, apart] {
            pows.append(Pow(p: CGPoint(x: p.x + dx, y: p.y), kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
    }

    /// What every card's end does, whichever boss: the bonus or not, the
    /// bullets to points, and a capsule where the boss is. A spell beaten
    /// with no hit taken and no bomb used is captured for its bonus.
    func closeCard(_ book: Spellbook, beaten: Bool, at p: CGPoint) {
        if book.card.isSpell {
            if beaten, book.clean {
                gain(book.bonus)
                spellsCaptured += 1
                callout = ("Spell Card Bonus!", clock)
                buzz(true)
            } else {
                callout = ("Bonus Failed", clock)
            }
        }
        for b in bombs where b.orb {
            gain(ArcadeRules.grazePoints)
            bursts.append(Burst(p: b.p, age: 0, life: 0.35, color: arcade.pow, reach: 5))
        }
        bombs.removeAll { $0.orb }
        if !book.isLast {
            pows.append(Pow(p: p, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
    }

    /// Any hit taken or bomb used spoils the spell in play.
    func spoilSpell() {
        boss?.book.clean = false
        ufo?.book.clean = false
        dragon?.book.clean = false
        hydra?.book.clean = false
    }

    /// The card in play, for the HUD.
    var spellShow: SpellShow? {
        let book: Spellbook? = boss.flatMap { $0.dyingAt == nil && clock - $0.start > 2.5 ? $0.book : nil }
            ?? ufo.flatMap { $0.dyingAt == nil && clock - $0.start > 3 ? $0.book : nil }
            ?? dragon.flatMap { $0.dyingAt == nil && clock - $0.start > 3 ? $0.book : nil }
            ?? hydra.flatMap { $0.dyingAt == nil && clock - $0.start > 3 ? $0.book : nil }
        guard let book else { return nil }
        return SpellShow(name: book.card.name, timeLeft: book.timeLeft(at: clock), startedAt: book.startedAt, spellsAfter: book.spellsAfter)
    }

    /// A hit on a card still holding against its timer: it glances off.
    func armored(_ p: CGPoint) {
        pop(p, arcade.star)
    }

    // MARK: Bitjelly

    func moveBoss(_ dt: Double) {
        guard var b = boss else { return }
        let t = clock - b.start
        b.flash = max(0, b.flash - dt)
        if let dying = b.dyingAt {
            // Comes apart in bursts for a second and a half, then drops two POWs.
            if rng.unit() < 0.5 {
                let at = CGPoint(x: b.p.x + (rng.unit() - 0.5) * 110, y: b.p.y + (rng.unit() - 0.5) * 80)
                pop(at, [arcade.snake, arcade.border, arcade.star][Int(rng.next() % 3)], big: true)
            }
            if clock - dying > 1.5 {
                spoils(at: b.p, apart: 24)
                boss = nil
                return
            }
            boss = b
            return
        }
        // Drifts in from the top, then sways across on a slow figure.
        let home = CGPoint(
            x: size.width / 2 + (size.width / 2 - 70) * CGFloat(sin(t * 0.45)),
            y: formationTop + 70 + 22 * CGFloat(sin(t * 0.8)),
        )
        let enter = min(1, t / 2.5)
        b.p = CGPoint(x: home.x, y: -80 + (home.y + 80) * enter)
        b.furious = fury(was: b.furious, at: b.p, reach: 90)
        // Out of time: the card ends uncaptured.
        if t > 2.5, b.book.timeLeft(at: clock) <= 0 {
            endCard(&b, beaten: false)
            if b.dyingAt != nil {
                boss = b
                return
            }
        }
        let card = b.book.index
        let density = tuning.density * (b.furious ? 1.4 : 1)
        guard t > 2.5, bombs.count < ArcadeRules.bulletCap else {
            boss = b
            return
        }
        switch card {
        case 1:
            let beat = Int((clock - b.book.startedAt) / ArcadeBoss.beatPeriod)
            if beat != b.beat {
                b.beat = beat
                BitjellySpells.pulse(beat: beat, from: CGPoint(x: b.p.x, y: b.p.y + 10), density: density, into: &bombs)
            }
        case 3:
            if clock - b.spiralAt > 0.07 / density {
                b.spiralAt = clock
                BitjellySpells.tendrils(clock: clock, from: CGPoint(x: b.p.x, y: b.p.y + 40), into: &bombs)
            }
            if clock - b.aimedAt > 1.3 {
                b.aimedAt = clock
                BitjellySpells.fan(from: CGPoint(x: b.p.x, y: b.p.y + 30), at: ship, into: &bombs)
            }
        case 4:
            if clock - b.spiralAt > 0.1 / density {
                b.spiralAt = clock
                BitjellySpells.flower(t: t, from: CGPoint(x: b.p.x, y: b.p.y + 10), density: density, into: &bombs)
            }
            let beat = Int(t / ArcadeBoss.beatPeriod)
            if beat != b.beat {
                b.beat = beat
                if beat % 2 == 0 { BitjellySpells.bigRing(beat: beat, from: CGPoint(x: b.p.x, y: b.p.y + 10), density: density, into: &bombs) }
            }
            if clock >= b.summonAt {
                b.summonAt = clock + 3
                summon(from: CGPoint(x: b.p.x, y: b.p.y + 36), enraged: true)
            }
        default:
            // The plain attacks between spells. Furious, they are its danmaku.
            if b.furious {
                danmaku(&b, t: t)
                if clock >= b.summonAt {
                    b.summonAt = clock + 3.5
                    summon(from: CGPoint(x: b.p.x, y: b.p.y + 36), enraged: true)
                }
                boss = b
                return
            }
            // The second plain attack presses harder: denser rings, faster shots.
            let enraged = card >= 2
            let origin = CGPoint(x: b.p.x, y: b.p.y + 10)
            func orb(_ from: CGPoint, angle a: Double, speed v: Double, _ kind: BulletKind = .orb, tint: Int = 0) {
                bombs.append(Bomb(p: from, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint))
            }
            // A ring on every contraction, rotated a little each time.
            let beat = Int(t / ArcadeBoss.beatPeriod)
            if beat != b.beat {
                b.beat = beat
                let n = Int(Double(enraged ? 22 : 16) * tuning.density)
                for k in 0 ..< n {
                    orb(origin, angle: Double(k) / Double(n) * 2 * .pi + Double(beat) * 0.26, speed: enraged ? 135 : 115, tint: enraged ? 3 : 0)
                }
            }
            // Between rings, a two-armed spiral turning under the bell.
            if clock - b.spiralAt > (enraged ? 0.16 : 0.24) / tuning.density {
                b.spiralAt = clock
                let a = t * 2.1
                for arm in 0 ..< 2 {
                    orb(origin, angle: .pi / 2 + sin(a) * 1.1 + Double(arm) * .pi, speed: 150, .rice, tint: 1)
                }
            }
            // An aimed fan of three.
            if clock - b.aimedAt > (enraged ? 0.8 : 1.1) {
                b.aimedAt = clock
                let from = CGPoint(x: b.p.x, y: b.p.y + 30)
                let aim = atan2(ship.y - from.y, ship.x - from.x)
                for k in -1 ... 1 {
                    orb(from, angle: aim + Double(k) * 0.22, speed: enraged ? 240 : 200, .kunai, tint: 2)
                }
            }
            // It calls its brood out of its bell, a different pack each time,
            // and a saucer whenever none is flying.
            if clock >= b.summonAt {
                b.summonAt = clock + (enraged ? 3.5 : 5)
                summon(from: CGPoint(x: b.p.x, y: b.p.y + 36), enraged: enraged)
            }
        }
        boss = b
    }

    /// A card ends, beaten or timed out; the next begins, or, after the last,
    /// the boss goes down.
    func endCard(_ b: inout ArcadeBoss, beaten: Bool) {
        let book = b.book
        closeCard(book, beaten: beaten, at: b.p)
        if book.isLast {
            b.dyingAt = clock
            // Beating it furious pays double, if the last card was taken clean.
            gain(b.furious && book.clean ? 10_000 : 5_000)
            buzz(true)
            return
        }
        b.book.advance(at: clock)
        cardRNG = SeededRNG(seed: b.book.seed(boss: 1, wave: wave))
        b.hp = b.book.hp(b.book.index)
        b.maxHP = b.hp
    }

    /// Furious: Touhou-thick. Two rings a beat curling opposite ways, two
    /// five-armed flowers turning against each other, and a seven-way fan at
    /// the ship.
    func danmaku(_ b: inout ArcadeBoss, t: Double) {
        guard bombs.count < ArcadeRules.bulletCap else { return }
        let enraged = b.book.index >= 2
        let origin = CGPoint(x: b.p.x, y: b.p.y + 10)
        func orb(_ from: CGPoint, angle a: Double, speed v: Double, curl: Double = 0, _ kind: BulletKind = .orb, tint: Int = 3) {
            bombs.append(Bomb(p: from, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint, curl: curl))
        }
        let beat = Int(t / ArcadeBoss.beatPeriod)
        if beat != b.beat {
            b.beat = beat
            let n = Int(Double(enraged ? 48 : 36) * tuning.density)
            for k in 0 ..< n {
                let a = Double(k) / Double(n) * 2 * .pi + Double(beat) * 0.26
                orb(origin, angle: a, speed: 125, curl: 0.35, .big, tint: 3)
                orb(origin, angle: a + .pi / Double(n), speed: 90, curl: -0.35, tint: 0)
            }
        }
        if clock - b.spiralAt > (enraged ? 0.07 : 0.09) / tuning.density {
            b.spiralAt = clock
            for arm in 0 ..< 5 {
                let step = Double(arm) / 5 * 2 * .pi
                orb(origin, angle: t * 1.9 + step, speed: 145, curl: 0.5, .star, tint: 2)
                orb(origin, angle: -t * 1.3 + step, speed: 115, curl: -0.5, .rice, tint: 5)
            }
        }
        if clock - b.aimedAt > 0.7 {
            b.aimedAt = clock
            let from = CGPoint(x: b.p.x, y: b.p.y + 30)
            let aim = atan2(ship.y - from.y, ship.x - from.x)
            for k in -3 ... 3 {
                orb(from, angle: aim + Double(k) * 0.14, speed: 230, .kunai, tint: 3)
            }
        }
    }

    func summon(from at: CGPoint, enraged: Bool) {
        let packs: [[BroodKind]] = [[.pip, .pip, .pip], [.bitling, .bitling], [.lantern, .bitling]]
        let pack = packs[summons % packs.count] + (enraged && summons % 2 == 0 ? [.pip] : [])
        for (i, kind) in pack.enumerated() {
            let off = CGFloat(i) - CGFloat(pack.count - 1) / 2
            var jelly = BroodJelly(kind, at: CGPoint(x: at.x + off * 22, y: at.y), v: CGVector(dx: off * 60, dy: 20), phase: cardRNG.unit())
            jelly.dodges = (kind == .bitling || kind == .pip) && cardRNG.unit() < 0.5
            brood.append(jelly)
        }
        if summons % 2 == 1 || enraged, !brood.contains(where: { $0.kind == .saucer }) {
            brood.append(BroodJelly(.saucer, at: at, phase: rng.unit()))
        }
        summons += 1
    }

    // MARK: The Abductor

    func moveUFO(_ dt: Double) {
        ufoLifting = false
        guard var u = ufo else { return }
        // Taken out while it steps and put back after, so what it holds is
        // changed where it is rather than copied first. The same below.
        ufo = nil
        if let dying = u.dyingAt {
            // Comes apart in bursts, then drops two POWs.
            if rng.unit() < 0.6 {
                let at = CGPoint(x: u.p.x + (rng.unit() - 0.5) * 140, y: u.p.y + (rng.unit() - 0.5) * 40)
                pop(at, [arcade.pow, arcade.border, arcade.star][Int(rng.next() % 3)], big: true)
            }
            if clock - dying > 1.8 {
                spoils(at: u.p, apart: 30)
                ufo = nil
                return
            }
            ufo = u
            return
        }
        u.furious = fury(was: u.furious, at: u.p, reach: 110)
        // Out of time: the card ends uncaptured.
        if clock - u.start > 3, u.book.timeLeft(at: clock) <= 0 {
            endCard(&u, beaten: false)
            if u.dyingAt != nil {
                ufo = u
                return
            }
        }
        // At the cap it holds its fire: what it would have shot goes nowhere.
        let before = bombs.count
        let orders = u.step(dt, clock: clock, ship: ship, size: size, top: formationTop, density: tuning.density, rng: &cardRNG, into: &bombs)
        if before >= ArcadeRules.bulletCap { bombs.removeSubrange(before...) }
        if let bay = orders.pods {
            for dx in [-16.0, 0, 16] {
                var pod = Diver(p: CGPoint(x: bay.x + dx, y: bay.y), v: CGVector(dx: 0, dy: 60), col: -1, row: Int(rng.next() % 3), age: 0.7, side: 1, alien: .mini)
                pod.hp = 1
                divers.append(pod)
            }
        }
        // The tractor beam lifts the ship toward the bay; touching the hull hurts.
        if !rolling, !idle, !ghost, u.inBeam(ship, bottom: size.height, clock: clock) {
            tractor += 90 * dt
            ufoLifting = true
        }
        ufo = u
    }

    func endCard(_ u: inout ArcadeUFO, beaten: Bool) {
        let book = u.book
        closeCard(book, beaten: beaten, at: u.p)
        u.curtain = nil
        if book.isLast {
            u.dyingAt = clock
            gain(u.furious && book.clean ? 16_000 : 8_000)
            buzz(true)
            return
        }
        u.book.advance(at: clock)
        cardRNG = SeededRNG(seed: u.book.seed(boss: 2, wave: wave))
        u.hp = u.book.hp(u.book.index)
        u.maxHP = u.hp
    }

    /// A hit on the saucer: a turret takes it if there is one there, the dome
    /// takes two, the hull one. Returns whether it hit anything.
    func damageUFO(at p: CGPoint, times: Int = 1) -> Bool {
        guard var u = ufo, u.dyingAt == nil else { return false }
        if let i = u.turret(at: p) {
            u.turrets[i].hp -= times
            pop(p, arcade.star)
            if u.turrets[i].hp <= 0 {
                bursts.append(Burst(p: u.turretPoint(u.turrets[i]), age: 0, life: 0.5, color: arcade.raider, reach: 22))
                gain(400)
            }
            ufo = u
            return true
        }
        guard u.hits(p) else { return false }
        let damage = min(times * (u.onDome(p) ? 2 : 1), u.hp - u.book.floor(of: u.maxHP, at: clock))
        guard damage > 0 else {
            armored(p)
            return true
        }
        u.hp -= damage
        u.flash = 0.06
        gain(10 * damage)
        pop(p, u.onDome(p) ? arcade.snake : arcade.star)
        if u.hp <= 0 { endCard(&u, beaten: true) }
        ufo = u
        return true
    }

    // MARK: Ryūjin

    func moveDragon(_ dt: Double) {
        guard var d = dragon else { return }
        dragon = nil
        if let dying = d.dyingAt {
            if rng.unit() < 0.6 {
                let q = d.body[Int(rng.next() % UInt64(ArcadeDragon.segments))]
                pop(q, [arcade.snake, arcade.pow, arcade.star][Int(rng.next() % 3)], big: true)
            }
            if clock - dying > 2 {
                spoils(at: d.head, apart: 30)
                dragon = nil
                return
            }
            dragon = d
            return
        }
        d.furious = fury(was: d.furious, at: d.head, reach: 110)
        if clock - d.start > 3, d.book.timeLeft(at: clock) <= 0 {
            endCard(&d, beaten: false)
            if d.dyingAt != nil {
                dragon = d
                return
            }
        }
        let before = bombs.count
        d.step(dt, clock: clock, ship: ship, size: size, top: formationTop, density: tuning.density * (d.furious ? 1.4 : 1), rng: &cardRNG, into: &bombs)
        if before >= ArcadeRules.bulletCap { bombs.removeSubrange(before...) }
        dragon = d
    }

    /// Only his pearl takes damage.
    func damageDragon(at p: CGPoint) {
        guard var d = dragon, d.dyingAt == nil else { return }
        guard d.hp - 1 >= d.book.floor(of: d.maxHP, at: clock) else {
            armored(p)
            return
        }
        d.hp -= 1
        d.flash = 0.06
        gain(10)
        pop(p, arcade.star)
        if d.hp <= 0 { endCard(&d, beaten: true) }
        dragon = d
    }

    func endCard(_ d: inout ArcadeDragon, beaten: Bool) {
        let book = d.book
        closeCard(book, beaten: beaten, at: d.pearl)
        if book.isLast {
            d.dyingAt = clock
            gain(d.furious && book.clean ? 18_000 : 9_000)
            buzz(true)
            return
        }
        d.book.advance(at: clock)
        cardRNG = SeededRNG(seed: d.book.seed(boss: 3, wave: wave))
        d.hp = d.book.hp(d.book.index)
        d.maxHP = d.hp
    }

    // MARK: Orochi

    func moveHydra(_ dt: Double) {
        guard var h = hydra else { return }
        hydra = nil
        if let dying = h.dyingAt {
            var none: [Bomb] = []
            h.step(dt, clock: clock, ship: ship, size: size, top: formationTop, density: 1, rng: &cardRNG, into: &none)
            if rng.unit() < 0.6 {
                let q = CGPoint(x: h.body.x + CGFloat(rng.unit() - 0.5) * 100, y: h.body.y + CGFloat(rng.unit() - 0.5) * 30)
                pop(q, [arcade.invader, arcade.raider, arcade.pow][Int(rng.next() % 3)], big: true)
            }
            if clock - dying > 2.2 {
                spoils(at: CGPoint(x: h.body.x, y: formationTop + 60), apart: 30)
                hydra = nil
                // The last boss on the schedule's last wave: the run is cleared.
                if wave == tuning.schedule.finalWave, !idle {
                    cleared = true
                    callout = ("Rush cleared!", clock)
                }
                return
            }
            hydra = h
            return
        }
        h.furious = fury(was: h.furious, at: h.body, reach: 110)
        if clock - h.start > 3, h.book.timeLeft(at: clock) <= 0 {
            endCard(&h, beaten: false)
            if h.dyingAt != nil {
                hydra = h
                return
            }
        }
        let before = bombs.count
        h.step(dt, clock: clock, ship: ship, size: size, top: formationTop, density: tuning.density * (h.furious ? 1.4 : 1), rng: &cardRNG, into: &bombs)
        if before >= ArcadeRules.bulletCap { bombs.removeSubrange(before...) }
        hydra = h
    }

    /// A hit on one of Orochi's heads; the most wounded are cut off when
    /// the card ends.
    func damageHydra(head i: Int, at p: CGPoint) {
        guard var h = hydra, h.dyingAt == nil else { return }
        guard h.hp - 1 >= h.book.floor(of: h.maxHP, at: clock) else {
            armored(p)
            return
        }
        h.hp -= 1
        h.necks[i].wounds += 1
        h.necks[i].flash = 0.06
        gain(10)
        pop(p, arcade.star)
        if h.hp <= 0 { endCard(&h, beaten: true) }
        hydra = h
    }

    func endCard(_ h: inout ArcadeHydra, beaten: Bool) {
        let book = h.book
        closeCard(book, beaten: beaten, at: h.body)
        for q in h.sever(forCard: book.index + 1, clock: clock) {
            bursts.append(Burst(p: q, age: 0, life: 0.6, color: arcade.raider, reach: 30))
            gain(1_000)
        }
        h.slash = nil
        if book.isLast {
            h.dyingAt = clock
            gain(h.furious && book.clean ? 24_000 : 12_000)
            buzz(true)
            return
        }
        h.book.advance(at: clock)
        cardRNG = SeededRNG(seed: h.book.seed(boss: 4, wave: wave))
        h.hp = h.book.hp(h.book.index)
        h.maxHP = h.hp
    }
}
