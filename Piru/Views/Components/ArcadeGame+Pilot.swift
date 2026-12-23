import SwiftUI

// The pilot that flies the backdrop's round (`ArcadeRules.Pilot`).
extension ArcadeGame {
    // MARK: Pilot

    /// What the pilot is shooting at, re-picked every couple of seconds.
    func pickFocus() {
        focusUntil = clock + 1.4 + rng.unit() * 1.6
        let present = formation.presentIndices
        if let d = divers.first(where: { !$0.returning && $0.age > 0.7 && $0.p.y < ship.y - 40 }), rng.unit() < 0.6 {
            let key = (d.col, d.row, d.side)
            focus = { [unowned self] in
                guard let d = divers.first(where: { ($0.col, $0.row, $0.side) == key && !$0.returning }) else { return nil }
                return (d.p.x, d.p.y, d.v.dx)
            }
        } else if let m = mothership, rng.unit() < 0.5 {
            let vx = m.vx
            focus = { [unowned self] in mothership.map { ($0.p.x, $0.p.y, vx) } }
        } else if !brood.isEmpty, rng.unit() < 0.6 {
            let phase = brood[Int(rng.next() % UInt64(brood.count))].phase
            focus = { [unowned self] in brood.first { $0.phase == phase }.map { ($0.p.x, $0.p.y, $0.v.dx) } }
        } else if !present.isEmpty {
            // The column nearest where the ship is headed, now and then another.
            let offsets = Array(Set(present.map { formation.members[$0].offset.x }))
            let nearest = offsets.min { abs(formation.origin.x + $0 - goal.x) < abs(formation.origin.x + $1 - goal.x) }!
            let col = rng.unit() < 0.7 ? nearest : offsets[Int(rng.next() % UInt64(offsets.count))]
            focus = { [unowned self] in
                // The lowest alien still in that column. Asked every step, so
                // it walks the formation rather than listing it.
                var low: CGPoint?
                for i in formation.members.indices where formation.members[i].present && formation.members[i].offset.x == col {
                    let p = formation.center(i)
                    if low.map({ p.y >= $0.y }) ?? true { low = p }
                }
                guard let low else { return nil }
                let lost = 1 - CGFloat(formation.liveCount) / CGFloat(formation.total)
                return (low.x, low.y, formation.dir * (20 + 4 * CGFloat(wave) + 40 * lost))
            }
        } else {
            focus = nil
        }
    }

    /// How bad it would be to be at `c`, arriving in `reach` seconds and
    /// staying a moment.
    func danger(at c: CGPoint, reach: Double) -> CGFloat {
        var d: CGFloat = 0
        for t in [reach, reach + 0.12, reach + 0.3, reach + 0.5] {
            let t = CGFloat(t)
            for b in bombs where near(CGPoint(x: b.p.x + b.v.dx * t, y: b.p.y + b.v.dy * t), c, 13, 15) { d += 60 }
            for q in divers where !q.returning && near(CGPoint(x: q.p.x + q.v.dx * t, y: q.p.y + q.v.dy * t), c, 22, 22) { d += 45 }
            for j in brood where near(CGPoint(x: j.p.x + j.v.dx * t, y: j.p.y + j.v.dy * t), c, 20, 20) { d += 45 }
            if let r = raid {
                for k in 0 ..< 5 where r.alive[k] {
                    let p = raiderPosition(r, k).0
                    if near(CGPoint(x: p.x + (r.fromLeft ? 110 : -110) * t, y: p.y), c, 18, 16) { d += 45 }
                }
            }
        }
        if bossHit(c, pad: 20) { d += 200 }
        return d
    }

    func pilot(_ dt: Double) {
        if focus == nil || clock >= focusUntil || focus?() == nil { pickFocus() }
        if clock >= decideAt {
            decideAt = clock + 0.08
            let aimAt = focus?(), rest = ArcadeRules.Pilot.home(ArcadeRules.home(in: size), at: clock)
            let yMin = ArcadeRules.home(in: size) - 114, yMax = min(size.height - 70, ArcadeRules.home(in: size) + 290)
            var best = goal, bestCost = CGFloat.infinity
            for ox in ArcadeRules.Pilot.offsets {
                for oy in ArcadeRules.Pilot.lifts {
                    let c = CGPoint(x: max(16, min(size.width - 16, ship.x + ox)), y: max(yMin, min(yMax, ship.y + oy)))
                    let dist = hypot(c.x - ship.x, c.y - ship.y), reach = Double(dist / 200)
                    var cost = danger(at: c, reach: reach)
                    // A led shot: aim where the target will be when a shot from c gets there.
                    if let aimAt {
                        let lead = aimAt.x + aimAt.vx * max(0, c.y - 10 - aimAt.y) / ArcadeRules.shotSpeed
                        cost += min(abs(c.x - lead), 100)
                    }
                    cost += abs(c.y - rest) * 0.05
                    cost += hypot(c.x - goal.x, c.y - goal.y) * 0.06 + dist * 0.03
                    if c.x < 34 || c.x > size.width - 34 { cost += 12 }
                    // And a falling POW is worth a detour.
                    for p in pows where hypot(p.p.x - c.x, p.p.y + 55 * CGFloat(reach) - c.y) < 24 { cost -= 45 }
                    if cost < bestCost { bestCost = cost; best = c }
                }
            }
            goal = best
        }
        // Steering: a capped speed and a capped change in it, so it curves.
        let a = ArcadeRules.Pilot.accel * CGFloat(dt), cap = ArcadeRules.Pilot.speed
        let want = CGVector(dx: max(-cap, min(cap, (goal.x - ship.x) * 5)), dy: max(-cap, min(cap, (goal.y - ship.y) * 5)))
        velocity.dx += max(-a, min(a, want.dx - velocity.dx))
        velocity.dy += max(-a, min(a, want.dy - velocity.dy))
        ship = CGPoint(x: max(16, min(size.width - 16, ship.x + velocity.dx * CGFloat(dt))), y: max(80, min(size.height - 50, ship.y + velocity.dy * CGFloat(dt))))
        aim = ship
        // Something about to land where it is going: roll through it.
        guard !rolling else { return }
        let soon = [0.06, 0.12, 0.18].contains { t in
            let t = CGFloat(t)
            let at = CGPoint(x: ship.x + velocity.dx * t, y: ship.y + velocity.dy * t)
            return bombs.contains { near(CGPoint(x: $0.p.x + $0.v.dx * t, y: $0.p.y + $0.v.dy * t), at, 9, 10) }
                || divers.contains { !$0.returning && near(CGPoint(x: $0.p.x + $0.v.dx * t, y: $0.p.y + $0.v.dy * t), at, 14, 13) }
        }
        if soon { roll() }
    }
}
