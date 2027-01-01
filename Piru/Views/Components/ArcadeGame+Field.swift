import SwiftUI

// Kurage Rush's movers: the ship against the maze, the guns, the waves
// coming in, the enemies and bullets in flight, and the snakes.
extension ArcadeGame {
    /// Whether the ship, at `p`, would be in a wall: its middle and both wingtips.
    func walled(_ p: CGPoint) -> Bool {
        let cell = ArcadeSnake.cell
        return [-7, 0, 7].contains { dx in
            wallKeys.contains(ArcadeMaze.key((Int((p.x + CGFloat(dx)) / cell), Int(p.y / cell))))
        }
    }

    /// A maze's walls stop the ship: it slides along one rather than into it.
    /// A ghost goes through, and so does a ship a wall was raised on top of.
    func slide(from: CGPoint, to: CGPoint) -> CGPoint {
        if ghost || walled(from) || !walled(to) { return to }
        let across = CGPoint(x: to.x, y: from.y)
        if !walled(across) { return across }
        let along = CGPoint(x: from.x, y: to.y)
        return walled(along) ? from : along
    }

    func fire(_ dt: Double) {
        launchRockets(dt)
        cooldown -= dt
        // Five-way from three guns is fifteen a volley: room for eight in the air.
        guard cooldown <= 0, !rolling, shots.count < 160 else { return }
        cooldown = (idle ? 0.32 : tuning.fireInterval) * (clock < speedUntil ? ArcadeRules.speedPace : 1)
        // The laser replaces the guns while it lasts.
        guard !laserOn else { return }
        // One, three or five ways: 100 apart at five, 120 at three. Focused,
        // the spread closes up into a tight stream.
        let ways = min(wideLevel, 2)
        let apart: CGFloat = wideLevel == 1 ? 120 : 100
        let narrow: CGFloat = focused ? 0.3 : 1
        for gun in guns {
            for way in -ways ... ways { shots.append(Shot(p: gun, vx: CGFloat(way) * apart * narrow, pierce: pierceLevel)) }
        }
    }

    func spawn() {
        if bossOut { return }
        if clock >= nextDiveAt {
            // An invader peels off the formation and dives at you.
            let present = formation.presentIndices
            if !present.isEmpty, divers.count(where: { $0.col >= 0 }) < 2 + wave / 2 {
                let slot = present[Int(rng.next() % UInt64(present.count))]
                let m = formation.members[slot]
                formation.members[slot].away = true
                let at = formation.center(slot)
                divers.append(Diver(p: at, v: .zero, col: slot, row: m.tint, age: 0, side: at.x < ship.x ? -1 : 1, alien: m.alien, hp: m.hp, dodges: rng.unit() < 0.45))
            }
            // The swarm: after the fruit, more pour in over the top as well.
            if hunting {
                let x = 20 + rng.unit() * (size.width - 40)
                divers.append(Diver(p: CGPoint(x: x, y: -12), v: .zero, col: -1, row: Int(rng.next() % 3), age: 0.7, side: 1))
            }
            nextDiveAt = clock + (hunting ? max(0.45, 1.2 - Double(wave) * 0.08) : max(1.2, 3.2 - Double(wave) * 0.25))
        }
        if raid == nil, clock >= nextRaidAt, !tuning.scripted {
            raid = ArcadeRaid(start: clock, fromLeft: rng.unit() < 0.5)
        }
        if wave >= 2, mothership == nil, clock >= nextMothershipAt, !tuning.scripted {
            let fromLeft = rng.unit() < 0.5
            mothership = ArcadeMothership(p: CGPoint(x: fromLeft ? -24 : size.width + 24, y: formationTop - 18), vx: fromLeft ? 80 : -80)
        }
    }

    func raiderPosition(_ raid: ArcadeRaid, _ i: Int) -> (CGPoint, Double) {
        raid.position(i, at: clock, top: formationTop, width: size.width)
    }

    func moveEnemies(_ dt: Double) {
        let head = snake.head
        // Stepped where they stand, the ones still flying moved up to close
        // the gaps: no second array.
        var kept = 0
        for i in divers.indices {
            var d = divers[i]
            let slot = d.col >= 0 ? formation.center(d.col) : .zero
            // It comes in on a flank, beside the ship on the side it is already
            // on, and cuts in only once it is low, so holding still under your
            // own fire does not line the dive up in front of the gun.
            let committed = d.p.y > ship.y - 100
            let flank = committed ? ship : CGPoint(x: ship.x + (d.p.x < ship.x ? -20 : 20), y: ship.y)
            let flying = ArcadeRules.steer(&d, toward: flank, slot: slot, bottom: size.height + 20, dt: dt, speed: (hunting ? 1.25 : 1.1) * CGFloat(tuning.diveSpeed))
            if flying, d.dodges, !d.returning, d.age > 0.7, !committed {
                dodge(&d.p, agility: d.alien.agility, dt: dt)
            }
            // A bomber lays spreads on its way down.
            if flying, !idle, d.alien == .bomber, !d.returning, d.age > 0.7, rng.unit() < 1.4 * dt * tuning.enemyFire {
                for way in -1 ... 1 {
                    let a = Double.pi / 2 + Double(way) * 0.35
                    bombs.append(Bomb(p: d.p, v: CGVector(dx: cos(a) * 130, dy: sin(a) * 130), orb: true, kind: .rice, tint: 0))
                }
            }
            if !flying {
                formation.members[d.col].away = false
                formation.members[d.col].hp = d.hp
                continue
            }
            // Once the snake is hunting, the aliens give it a wide berth, so it
            // has to come for you through the swarm instead of eating it.
            if hunting {
                let dx = d.p.x - head.x, dy = d.p.y - head.y
                let dist = hypot(dx, dy)
                if dist < 56, dist > 0.1 {
                    let push = 160 * (1 - dist / 56) * dt
                    d.p.x += dx / dist * push
                    d.p.y += dy / dist * push
                }
            }
            if d.returning, d.col < 0 { continue }
            divers[kept] = d
            kept += 1
        }
        divers.removeLast(divers.count - kept)
        let hover = size.height * 0.46
        var lifted = false
        for i in brood.indices {
            if let orb = brood[i].swim(toward: ship, hover: hover, t: clock, dt: dt) {
                bombs.append(Bomb(p: orb, v: CGVector(dx: 0, dy: ArcadeRules.bombSpeed), orb: true, tint: 2))
            }
            // The quick ones sidestep your fire too; Lantern and Saucer are
            // the slow, tough ones and take it.
            if brood[i].dodges, brood[i].p.y < ship.y - 100 {
                dodge(&brood[i].p, agility: brood[i].kind == .pip ? 0.7 : 0.5, dt: dt)
            }
            guard brood[i].kind == .saucer, brood[i].beaming(at: clock) else { continue }
            // The tractor beam: lifts the ship while it stays in the cone; a
            // wingman caught in it is taken.
            if !rolling, !idle, !ghost, brood[i].inBeam(ship, bottom: size.height) {
                tractor += 70 * dt
                lifted = true
                if near(ship, brood[i].p, 14, 12) {
                    hurt(by: .tractorBeam)
                    brood[i].beamUntil = clock
                    tractor = 0
                }
            }
            if !ghost, !brood[i].tookWingman, let w = wingmanSpots.firstIndex(where: { brood[i].inBeam($0, bottom: size.height) }) {
                brood[i].tookWingman = true
                loseWingman(at: w)
            }
        }
        if !lifted, !ufoLifting { tractor = max(0, tractor - 140 * dt) }
        brood.removeAll { $0.p.y > size.height + 24 || $0.p.x < -40 || $0.p.x > size.width + 40 }
        if var m = mothership {
            m.p.x += m.vx * dt
            m.flash = max(0, m.flash - dt)
            mothership = m.p.x < -40 || m.p.x > size.width + 40 ? nil : m
            if mothership == nil { nextMothershipAt = clock + 16 + rng.unit() * 8 }
        }
        guard var r = raid else { return }
        var gone = true
        for i in 0 ..< 5 {
            let (p, t) = raiderPosition(r, i)
            if t < 0 || (p.x > -30 && p.x < size.width + 30) { gone = false }
            // Each raider throws one bomb at the ship as it crosses.
            if r.alive[i], !r.fired[i], t > 1.2, p.x > 0, p.x < size.width {
                r.fired[i] = true
                let dx = ship.x - p.x, dy = ship.y - p.y
                let d = max(1, hypot(dx, dy))
                bombs.append(Bomb(p: p, v: CGVector(dx: dx / d * 170, dy: dy / d * 170)))
            }
        }
        raid = r
        if gone {
            raid = nil
            nextRaidAt = clock + (hunting ? 10 : 15)
        }
    }

    /// `theirs`: the step everyone else's fire takes, shorter under Slow-mo.
    func moveProjectiles(_ dt: Double, theirs: Double) {
        moveRockets(dt)
        for i in shots.indices {
            shots[i].p.x += shots[i].vx * dt
            shots[i].p.y -= ArcadeRules.shotSpeed * dt
        }
        shots.removeAll { $0.p.y < -10 || $0.p.x < -10 || $0.p.x > size.width + 10 }
        for i in bombs.indices {
            if bombs[i].wait > 0 {
                bombs[i].wait -= theirs
                continue
            }
            if bombs[i].curl != 0 {
                let a = bombs[i].curl * theirs, v = bombs[i].v
                bombs[i].v = CGVector(dx: v.dx * cos(a) - v.dy * sin(a), dy: v.dx * sin(a) + v.dy * cos(a))
            }
            bombs[i].p.x += bombs[i].v.dx * theirs * tuning.bulletSpeed
            bombs[i].p.y += bombs[i].v.dy * theirs * tuning.bulletSpeed
        }
        bombs.removeAll { $0.p.y > size.height + 10 || $0.p.y < -10 || $0.p.x < -10 || $0.p.x > size.width + 10 }
        let pulls = clock < magnetUntil
        for i in pows.indices {
            pows[i].p.y += 55 * dt
            // The magnet: a capsule in reach leaves its fall and comes to you.
            let dx = ship.x - pows[i].p.x, dy = ship.y - pows[i].p.y
            let far = hypot(dx, dy)
            if pulls, far < ArcadeRules.magnetReach, far > 1 {
                let step = min(far, ArcadeRules.magnetPull * dt)
                pows[i].p.x += dx / far * step
                pows[i].p.y += dy / far * step
            }
        }
        pows.removeAll { $0.p.y > size.height + 20 }
    }

    // MARK: Snake

    func stepSnake(_ dt: Double) {
        guard !snakeAway else { return }
        snakeClock += dt
        // Set on you, it winds up to its hunting pace over three seconds
        // rather than lunging from the first step.
        let windUp = egg.map { min(1, (clock - $0.at) / 3) } ?? 1
        // Hebi's speed level: every fruit it has eaten takes a little off its
        // wait, down to a floor, and a time attack runs it at Hebi's quicker
        // tick (two thirds of the classic one).
        let base = max(0.13, 0.19 - 0.002 * Double(snakeSpeed)) * (deadline == nil ? 1 : 2.0 / 3)
        // And its mood sets the pace on top: a greedy one roams quicker, a shy
        // one hunts slower, a vengeful one faster.
        let interval = (hunting ? max(0.1, base - 0.05 * windUp) * mood.huntPace : base * mood.roamPace) * tuning.snakePace
        while snakeClock >= interval {
            snakeClock -= interval
            let cell = ArcadeSnake.cell
            let goal: ArcadeSnake.Cell = if charmed, let prey = nearestPrey(to: snake.head) {
                (Int(prey.x / cell), Int(prey.y / cell))
            } else if hunting {
                // A shy snake hunts at a distance, hovering above you.
                (Int(ship.x / cell), Int(ship.y / cell) - (mood == .shy ? 6 : 0))
            } else {
                snake.food ?? (snake.cols / 2, snake.skyRows / 2)
            }
            let solid = rivals.isEmpty ? wallKeys : wallKeys.union(rivals.flatMap { $0.body.map(ArcadeMaze.key) })
            switch snake.step(toward: goal, rng: &rng, solid: solid) {
            case .moved: break
            case .bit:
                pop(snake.head, snake.kind.color(arcade))
            case .ate:
                snakeSpeed += 1
                serveFood()
                // A greedy snake grows fastest of all.
                if mood == .greedy { snake.growth += 1 }
            case let .crashed(at):
                snakeCrashed(at: at)
            }
            stepRivals()
        }
    }

    /// A battle's snakes take their step with the snake's. Each goes for the
    /// fruit, eats it if it gets there first, and dies boxed in, as in Hebi.
    func stepRivals() {
        guard !rivals.isEmpty else { return }
        let mine = Set(snake.body.map(ArcadeMaze.key))
        var alive: [ArcadeRival] = []
        for i in rivals.indices {
            var rival = rivals[i]
            let others = Set(rivals.indices.filter { $0 != i }.flatMap { rivals[$0].body.map(ArcadeMaze.key) })
            let moved = rival.step(toward: snake.food, rng: &rng) { c in
                let key = ArcadeMaze.key(c)
                return snake.inside(c) && !wallKeys.contains(key) && !mine.contains(key) && !others.contains(key)
            }
            guard moved else {
                // Hebi pays for a rival however it goes.
                award(ArcadeRival.points, at: rival.head)
                pop(rival.head, arcade.star, big: true)
                continue
            }
            if let f = snake.food, f == rival.body[0] {
                rival.growth += 1
                if snake.hitsLeft > 1 {
                    snake.hitsLeft -= 1
                } else {
                    serveFood()
                }
            }
            rivals[i] = rival
            alive.append(rival)
        }
        rivals = alive
    }

    /// Sidesteps the nearest bullet coming up underneath, away from its line.
    /// `agility` scales how hard. Only about half of them try (`dodges`, rolled
    /// when each one sets off), they see a bullet late, and nothing dodges a
    /// whole spread, so a player holding still still wins most dives.
    func dodge(_ p: inout CGPoint, agility: CGFloat, dt: Double) {
        var threat: Shot?
        for s in shots where s.p.y > p.y && s.p.y - p.y < 70 && abs(s.p.x - p.x) < 14 {
            if threat.map({ s.p.y < $0.p.y }) ?? true { threat = s }
        }
        guard let threat else { return }
        let away: CGFloat = threat.p.x == p.x ? (p.x < size.width / 2 ? 1 : -1) : (p.x > threat.p.x ? 1 : -1)
        p.x = max(10, min(size.width - 10, p.x + away * 110 * agility * CGFloat(dt)))
    }

    /// Charmed, the snake goes for the nearest alien or jelly instead.
    func nearestPrey(to head: CGPoint) -> CGPoint? {
        var nearest: CGPoint?, distance = CGFloat.infinity
        func consider(_ p: CGPoint) {
            let d = hypot(p.x - head.x, p.y - head.y)
            if d < distance { distance = d; nearest = p }
        }
        for m in formation.members.indices where formation.members[m].present { consider(formation.center(m)) }
        for d in divers { consider(d.p) }
        for j in brood where j.kind != .saucer { consider(j.p) }
        return nearest
    }
}
