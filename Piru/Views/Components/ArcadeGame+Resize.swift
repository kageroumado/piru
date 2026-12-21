import SwiftUI

// The round carried on into a window of another size (`resize(to:)`): a
// folding phone opened or closed, a turn, a split view, a Mac window drawn
// wider. Everything of the run (score, wave, lives, bombs, powers, the boss's
// health and card, every clock) stays as it was; only where things are
// moves. No random number is drawn here, so a seeded run stays the run its
// seed makes.
extension ArcadeGame {
    /// Moves everything on the field from a field `old` to the one it is now,
    /// and lays out again what is laid out from the field's size. (The
    /// floating numbers, private to the round's own file, move in `resize`.)
    func remap(from old: CGSize) {
        let new = size
        let move = Self.mover(from: old, to: new)

        ship = move(ship)
        ship = CGPoint(x: max(16, min(new.width - 16, ship.x)), y: max(80, min(new.height - 50, ship.y)))
        target = move(aim)
        goal = move(goal)

        remapFormation(from: old, move: move)
        for i in divers.indices { divers[i].p = move(divers[i].p) }
        for i in brood.indices { brood[i].p = move(brood[i].p) }
        if let m = mothership { mothership?.p = move(m.p) }
        remapRaid(from: old, move: move)

        for i in shots.indices { shots[i].p = move(shots[i].p) }
        for i in rockets.indices { rockets[i].p = move(rockets[i].p) }
        for i in bombs.indices { bombs[i].p = move(bombs[i].p) }
        for i in pows.indices { pows[i].p = move(pows[i].p) }
        for i in bursts.indices { bursts[i].p = move(bursts[i].p) }
        if let e = egg { egg = (e.at, move(e.p), e.fruit) }

        if let b = boss { boss?.p = move(b.p) }
        if var u = ufo {
            u.p = move(u.p)
            if var c = u.curtain {
                c.columns = c.columns.map { move(CGPoint(x: $0, y: 0)).x }
                u.curtain = c
            }
            ufo = u
        }
        dragon?.remap(move)
        if var h = hydra {
            h.body = move(h.body)
            for i in h.necks.indices {
                h.necks[i].p = move(h.necks[i].p)
                h.necks[i].lungeTo = move(h.necks[i].lungeTo)
            }
            hydra = h
        }

        remapGrid(move: move)
    }

    /// Where a point on a field `old` lands on `new`: in proportion across
    /// the field, and a point off its edge (a boss still coming in, a ship
    /// crossing over the top) the same distance past the new edge, so it
    /// still comes in rather than being dropped as gone.
    static func mover(from old: CGSize, to new: CGSize) -> (CGPoint) -> CGPoint {
        func along(_ v: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
            v < 0 ? v : v > from ? to + (v - from) : v * to / from
        }
        return { p in CGPoint(x: along(p.x, old.width, new.width), y: along(p.y, old.height, new.height)) }
    }

    /// The formation keeps its spacing: its middle moves in proportion, its
    /// depth below the top scales, and it is put back inside its march and
    /// clear of the landing line, so a smaller field takes no life for it.
    private func remapFormation(from old: CGSize, move: (CGPoint) -> CGPoint) {
        let oldTop = max(110, old.height * 0.14)
        let present = formation.members.indices.filter { formation.members[$0].present }
        let xs = (present.isEmpty ? Array(formation.members.indices) : present).map { formation.center($0).x }
        guard let lo = xs.min(), let hi = xs.max() else { return }
        let middle = (lo + hi) / 2
        var dx = move(CGPoint(x: middle, y: 0)).x - middle
        let width = size.width
        if hi - lo <= width - 32 {
            dx = max(16 - lo, min(width - 16 - hi, dx))
        } else {
            dx = width / 2 - middle
        }
        formation.origin.x += dx
        formation.origin.y = formationTop + (formation.origin.y - oldTop) * size.height / old.height
        if let lowest = formation.lowestY, lowest > size.height - 100 {
            formation.origin.y = max(formationTop, formation.origin.y - (lowest - (size.height - 100)))
        }
    }

    /// A raid crosses at a fixed speed: its clock is set so its raiders
    /// stand where they would on the new field.
    private func remapRaid(from old: CGSize, move: (CGPoint) -> CGPoint) {
        guard var r = raid else { return }
        let (p, t) = r.position(0, at: clock, top: max(110, old.height * 0.14), width: old.width)
        let x = move(p).x
        let then = r.fromLeft ? (x + 20) / 110 : (size.width + 20 - x) / 110
        r.start += t - Double(then)
        raid = r
    }

    /// The snake, its rivals, its fruit and a maze's walls, on a grid of the
    /// new field's cells.
    private func remapGrid(move: (CGPoint) -> CGPoint) {
        let cell = ArcadeSnake.cell
        let cols = Int(size.width / cell), rows = Int(size.height / cell)
        let skyRows = Int(size.height * 0.52 * 0.9 / cell)
        func moved(_ c: ArcadeSnake.Cell) -> ArcadeSnake.Cell {
            let p = move(ArcadeSnake.center(c))
            return (Int(floor(p.x / cell)), Int(floor(p.y / cell)))
        }
        snake.cols = cols
        snake.rows = rows
        snake.skyRows = skyRows
        snake.body = Self.carry(snake.body, to: moved(snake.body[0]), cols: cols, rows: rows)
            ?? ArcadeSnake.fresh(cols: cols, row: skyRows / 2)
        rivals = rivals.compactMap { rival in
            var rival = rival
            guard let body = Self.carry(rival.body, to: moved(rival.body[0]), cols: cols, rows: rows) else { return nil }
            rival.body = body
            return rival
        }
        if !walls.isEmpty {
            // Raised again for the new field, as a maze wave raises them.
            let row = Int((ArcadeRules.home(in: size) - 150) / cell)
            walls = ArcadeMaze.walls(cols: cols, row: row)
            wallKeys = Set(walls.map(ArcadeMaze.key))
        }
        var taken = Set(snake.body.map(ArcadeMaze.key)).union(wallKeys)
        for r in rivals { taken.formUnion(r.body.map(ArcadeMaze.key)) }
        if let f = snake.food {
            let c = Self.free(near: moved(f), cols: cols, skyRows: skyRows, taken: taken)
            snake.food = c
            if let c { taken.insert(ArcadeMaze.key(c)) }
        }
        if let n = snake.nextFood {
            snake.nextFood = Self.free(near: moved(n), cols: cols, skyRows: skyRows, taken: taken)
        }
    }

    /// A body moved whole so its head lands on `head`, then pushed in until
    /// every cell is on the field: nil when it is longer than the field holds.
    static func carry(_ body: [ArcadeSnake.Cell], to head: ArcadeSnake.Cell, cols: Int, rows: Int) -> [ArcadeSnake.Cell]? {
        guard let first = body.first else { return body }
        var dx = head.x - first.x, dy = head.y - first.y
        let xs = body.map(\.x), ys = body.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(),
              x1 - x0 < cols, y1 - y0 < rows else { return nil }
        dx = max(-x0, min(cols - 1 - x1, dx))
        dy = max(-y0, min(rows - 1 - y1, dy))
        return body.map { ($0.x + dx, $0.y + dy) }
    }

    /// The free sky cell nearest `c`, ring by ring outward, the same one
    /// every time: nil only on a field with no free sky at all.
    static func free(near c: ArcadeSnake.Cell, cols: Int, skyRows: Int, taken: Set<Int>) -> ArcadeSnake.Cell? {
        guard cols > 0, skyRows > 0 else { return nil }
        let at: ArcadeSnake.Cell = (max(0, min(cols - 1, c.x)), max(0, min(skyRows - 1, c.y)))
        for ring in 0 ... max(cols, skyRows) {
            for y in at.y - ring ... at.y + ring {
                for x in at.x - ring ... at.x + ring where max(abs(x - at.x), abs(y - at.y)) == ring {
                    guard x >= 0, x < cols, y >= 0, y < skyRows, !taken.contains(ArcadeMaze.key((x, y))) else { continue }
                    return (x, y)
                }
            }
        }
        return nil
    }
}
