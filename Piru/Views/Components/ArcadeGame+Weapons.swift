import SwiftUI

// Kurage Rush's weapons that are more than a number on the guns: the
// orbitals round the ship and the homing rockets.
extension ArcadeGame {
    // MARK: Orbitals

    /// Where the orbitals are: evenly round the ship, turning. Inside the
    /// bubble they swing wider.
    var orbitalSpots: ArcadeSpots {
        var spots = ArcadeSpots()
        let n = orbitalLevel * 2
        let r: CGFloat = shield > 0 ? 34 : 24
        for k in 0 ..< n {
            let a = clock * 3.2 + Double(k) / Double(n) * 2 * .pi
            spots.append(CGPoint(x: ship.x + r * CGFloat(cos(a)), y: ship.y + r * CGFloat(sin(a))))
        }
        return spots
    }

    /// Orbitals swat any bullet they touch, and bump what they pass through
    /// five times a second.
    func orbit(_ dt: Double) {
        guard orbitalLevel > 0 else { return }
        let spots = orbitalSpots
        bombs.removeAll { b in
            guard spots.contains(where: { near(b.p, $0, 7, 7) }) else { return false }
            pop(b.p, arcade.pow)
            return true
        }
        orbitalTick -= dt
        guard orbitalTick <= 0 else { return }
        orbitalTick = 0.2
        for o in spots {
            if let m = formation.firstPresent(where: { near(o, formation.center($0), 11, 10) }) { damageMember(m, at: o) }
            if let d = divers.firstIndex(where: { near(o, $0.p, 11, 10) }) { damageDiver(d, at: o) }
            if let j = brood.firstIndex(where: { $0.kind != .saucer && near(o, $0.p, $0.kind.reach.width + 2, $0.kind.reach.height + 2) }) { damageJelly(j, at: o) }
        }
    }

    // MARK: Missiles

    /// Every gun puts out a pair, one either side, on the missiles' own beat.
    func launchRockets(_ dt: Double) {
        guard missileLevel > 0 else { return }
        missileCooldown -= dt
        guard missileCooldown <= 0, !rolling, rockets.count < 24 else { return }
        missileCooldown = missileLevel == 1 ? 1.0 : 0.6
        for gun in guns {
            rockets.append(ArcadeRocket(p: CGPoint(x: gun.x - 8, y: gun.y + 6), v: CGVector(dx: -70, dy: -110)))
            rockets.append(ArcadeRocket(p: CGPoint(x: gun.x + 8, y: gun.y + 6), v: CGVector(dx: 70, dy: -110)))
        }
    }

    /// The nearest thing worth a rocket, above `p`.
    func rocketTarget(from p: CGPoint) -> CGPoint? {
        var best: CGPoint?, bestDistance = CGFloat.infinity
        func consider(_ q: CGPoint) {
            guard q.y < p.y else { return }
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < bestDistance { bestDistance = d; best = q }
        }
        for m in formation.members.indices where formation.members[m].present { consider(formation.center(m)) }
        for d in divers where !d.returning { consider(d.p) }
        for j in brood { consider(j.p) }
        for r in rivals { consider(r.head) }
        if let m = mothership { consider(m.p) }
        if let r = raid { for k in 0 ..< 5 where r.alive[k] { consider(raiderPosition(r, k).0) } }
        if let b = boss, b.dyingAt == nil { consider(b.p) }
        if let u = ufo, u.dyingAt == nil { consider(u.p) }
        if let d = dragon, d.dyingAt == nil { consider(d.pearl) }
        if let h = hydra, h.dyingAt == nil { for i in h.living { consider(h.necks[i].p) } }
        return best
    }

    func moveRockets(_ dt: Double) {
        guard !rockets.isEmpty else { return }
        for i in rockets.indices {
            var r = rockets[i]
            r.age += dt
            // It turns toward its target at a capped rate, and speeds up.
            let speed = min(380, hypot(r.v.dx, r.v.dy) + 520 * CGFloat(dt))
            var heading = atan2(r.v.dy, r.v.dx)
            if let t = rocketTarget(from: r.p) {
                let want = atan2(t.y - r.p.y, t.x - r.p.x)
                let turn = remainder(want - heading, 2 * .pi)
                heading += max(-4.5 * CGFloat(dt), min(4.5 * CGFloat(dt), turn))
            }
            r.v = CGVector(dx: cos(heading) * speed, dy: sin(heading) * speed)
            r.p.x += r.v.dx * CGFloat(dt)
            r.p.y += r.v.dy * CGFloat(dt)
            rockets[i] = r
        }
        rockets.removeAll { $0.age > 3 || $0.p.y < -20 || $0.p.x < -20 || $0.p.x > size.width + 20 }
    }

    /// Something a rocket would burst on, within `r` of `p`. A maze's wall
    /// stops a rocket as it stops everything else that is fired.
    func somethingNear(_ p: CGPoint, _ r: CGFloat) -> Bool {
        func close(_ q: CGPoint, _ reach: CGFloat) -> Bool { hypot(q.x - p.x, q.y - p.y) < reach }
        if !wallKeys.isEmpty, wallKeys.contains(ArcadeMaze.key((Int(p.x / ArcadeSnake.cell), Int(p.y / ArcadeSnake.cell)))) { return true }
        if bossHit(p) || ufo?.hits(p, pad: r) == true { return true }
        if let d = dragon, d.pearlHit(p, pad: r) || d.bodyHit(p, pad: r * 0.5) { return true }
        if let h = hydra, h.head(at: p, pad: r) != nil || h.bodyHit(p, pad: r * 0.5) { return true }
        if formation.firstPresent(where: { close(formation.center($0), r) }) != nil { return true }
        if divers.contains(where: { close($0.p, r) }) || brood.contains(where: { close($0.p, r) }) { return true }
        if rivals.contains(where: { close($0.head, r) }) { return true }
        if let m = mothership, close(m.p, r + 8) { return true }
        if let raid, (0 ..< 5).contains(where: { raid.alive[$0] && close(raiderPosition(raid, $0).0, r) }) { return true }
        return false
    }

    /// A rocket bursts: one hit to everything in the blast, three to Bitjelly.
    /// The fruit is left alone; bursting it stays your choice.
    func blast(at p: CGPoint) {
        // Payload upgrades widen it; Pierce with missiles widens it again.
        let reach = 36 * CGFloat(tuning.blastScale) * (pierceLevel > 0 ? 1.4 : 1)
        func inside(_ q: CGPoint) -> Bool { hypot(q.x - p.x, q.y - p.y) < reach }
        for (color, r, life) in [(arcade.pow, 18.0, 0.35), (arcade.raider, 34.0, 0.5)] {
            bursts.append(Burst(p: p, age: 0, life: life, color: color, reach: r))
        }
        if bossHit(p, pad: reach) {
            for _ in 0 ..< 3 { damageBoss(at: p) }
        }
        if let d = dragon, d.pearlHit(p, pad: reach) {
            for _ in 0 ..< 3 { damageDragon(at: d.pearl) }
        }
        if let h = hydra, let i = h.head(at: p, pad: reach) {
            for _ in 0 ..< 3 { damageHydra(head: i, at: h.necks[i].p) }
        }
        if let u = ufo, u.hits(p, pad: reach) {
            // A standing turret in reach takes it; otherwise the hull, at its nearest point.
            let turret = u.turrets.first { $0.hp > 0 && hypot(u.turretPoint($0).x - p.x, u.turretPoint($0).y - p.y) < reach }
            let hull = CGPoint(x: min(max(p.x, u.p.x - ArcadeUFO.halfWidth + 4), u.p.x + ArcadeUFO.halfWidth - 4), y: u.p.y)
            _ = damageUFO(at: turret.map { u.turretPoint($0) } ?? hull, times: 3)
        }
        for m in formation.presentIndices where inside(formation.center(m)) {
            damageMember(m, at: formation.center(m))
        }
        for d in divers.indices.reversed() where inside(divers[d].p) {
            damageDiver(d, at: divers[d].p)
        }
        for j in brood.indices.reversed() where inside(brood[j].p) {
            damageJelly(j, at: brood[j].p)
        }
        for i in rivals.indices.reversed() where inside(rivals[i].head) {
            killRival(i)
        }
        if let m = mothership, hypot(m.p.x - p.x, m.p.y - p.y) < reach + 8 { damageMothership(at: m.p) }
        if let r = raid {
            for k in 0 ..< 5 where r.alive[k] && inside(raiderPosition(r, k).0) {
                damageRaider(k)
            }
        }
    }
}
