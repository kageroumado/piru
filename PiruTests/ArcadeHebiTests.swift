import CoreGraphics
import Testing
@testable import Piru

/// Hebi's own rules, as the arcade round carries them (`ArcadeHebi.swift`).
@MainActor
@Suite("Hebi's rules in the arcade")
struct ArcadeHebiTests {
    // MARK: Fruit

    @Test
    func `The four foods come up at Hebi's odds`() {
        var rng = SeededRNG(seed: 0x4EB1)
        var seen: [ArcadeFruit: Int] = [:]
        let draws = 20_000
        for _ in 0 ..< draws { seen[ArcadeFruit.roll(&rng), default: 0] += 1 }
        for (fruit, share) in [(ArcadeFruit.normal, 0.70), (.bonus, 0.15), (.golden, 0.10), (.boss, 0.05)] {
            #expect(abs(Double(seen[fruit, default: 0]) / Double(draws) - share) < 0.015, "\(fruit)")
        }
    }

    @Test
    func `A plain fruit pays what it always paid, and only the boss fruit takes three`() {
        #expect(ArcadeFruit.normal.points == 200)
        #expect(ArcadeFruit.allCases.filter { $0.hits > 1 } == [.boss])
        #expect(ArcadeFruit.boss.hits == 3)
    }

    @Test
    func `The snake takes three bites to finish a boss fruit, and grows with each`() {
        var snake = ArcadeSnake(cols: 20, rows: 20, skyRows: 10)
        snake.body = [(5, 5), (4, 5), (3, 5)]
        snake.dir = (1, 0)
        snake.food = (8, 5)
        snake.kind = .boss
        snake.hitsLeft = ArcadeFruit.boss.hits
        var rng = SeededRNG(seed: 7)
        var bites = 0, eaten = false
        for _ in 0 ..< 60 where !eaten {
            switch snake.step(toward: (8, 5), rng: &rng) {
            case .bit:
                bites += 1
                #expect(snake.food.map { $0 == (8, 5) } == true)
            case .ate: eaten = true
            case .moved: break
            case .crashed: Issue.record("it crashed on an open field")
            }
        }
        #expect(eaten)
        #expect(bites == 2)
        #expect(snake.food == nil)
        #expect(snake.body.count == 6)
    }

    @Test
    func `The fruit it is served is the kind that was marked, with that kind's hits`() {
        var snake = ArcadeSnake(cols: 20, rows: 20, skyRows: 10)
        var rng = SeededRNG(seed: 3)
        snake.placeFood(&rng)
        for _ in 0 ..< 200 {
            let marked = snake.nextKind
            snake.placeFood(&rng)
            #expect(snake.kind == marked)
            #expect(snake.hitsLeft == marked.hits)
        }
    }

    // MARK: Combo

    @Test
    func `The combo steps through Hebi's multipliers, five kills to a step of Hebi's`() {
        #expect(ArcadeCombo.multiplier(for: 0) == 1)
        #expect(ArcadeCombo.multiplier(for: 9) == 1)
        #expect(ArcadeCombo.multiplier(for: 10) == 1.5)
        #expect(ArcadeCombo.multiplier(for: 20) == 2)
        #expect(ArcadeCombo.multiplier(for: 30) == 3)
        #expect(ArcadeCombo.multiplier(for: 49) == 3)
        #expect(ArcadeCombo.multiplier(for: 50) == 5)
    }

    @Test
    func `A combo holds while kills keep coming and starts over after Hebi's two seconds`() {
        var combo = ArcadeCombo()
        var raised = 0
        for k in 0 ..< 12 where combo.bump(at: Double(k) * 0.5) { raised += 1 }
        #expect(combo.count == 12)
        #expect(raised == 1)
        #expect(combo.live(at: 5.5 + ArcadeCombo.window) == 12)
        #expect(combo.live(at: 5.5 + ArcadeCombo.window + 0.1) == 0)
        _ = combo.bump(at: 20)
        #expect(combo.count == 1)
        combo.drop()
        #expect(combo.live(at: 20) == 0)
    }

    // MARK: Waves

    @Test
    func `Maze, Battle and Time Attack each come once in Hebi's ten waves, and the tenth is a boss's`() {
        let kinds = (1 ... 10).map { ArcadeWave.kind(of: $0) }
        #expect(kinds == [.classic, .classic, .maze, .classic, .classic, .battle, .classic, .timeAttack, .classic, .boss])
        #expect(ArcadeWave.kind(of: 13) == .maze)
    }

    @Test
    func `A maze leaves its middle open and hangs its posts from the bar`() {
        let cols = 36, row = 28
        let walls = ArcadeMaze.walls(cols: cols, row: row)
        let keys = Set(walls.map(ArcadeMaze.key))
        #expect(keys.count == walls.count)
        for x in cols / 2 - 3 ... cols / 2 + 3 { #expect(!keys.contains(ArcadeMaze.key((x, row)))) }
        #expect(keys.contains(ArcadeMaze.key((3, row))) && keys.contains(ArcadeMaze.key((cols - 4, row))))
        #expect(!keys.contains(ArcadeMaze.key((2, row))))
        #expect(walls.allSatisfy { $0.y >= row && $0.y <= row + 4 })
        #expect(walls.count(where: { $0.y > row }) == 8)
        #expect(ArcadeMaze.walls(cols: 10, row: 5).isEmpty)
    }

    @Test
    func `The snake goes round a wall rather than into it`() {
        var snake = ArcadeSnake(cols: 12, rows: 12, skyRows: 6)
        snake.body = [(5, 5), (4, 5), (3, 5)]
        snake.dir = (1, 0)
        let solid: Set<Int> = [ArcadeMaze.key((6, 5))]
        var rng = SeededRNG(seed: 1)
        for _ in 0 ..< 40 {
            _ = snake.step(toward: (9, 5), rng: &rng, solid: solid)
            #expect(!snake.body.contains { $0 == (6, 5) })
        }
    }

    // MARK: Rivals

    @Test
    func `A rival goes for the fruit, never reverses, and stays out of what is not open`() {
        var rival = ArcadeRival(at: (4, 4), dir: (1, 0), tint: 0)
        var rng = SeededRNG(seed: 11)
        let fruit: ArcadeSnake.Cell = (12, 9)
        var closest = Int.max
        for _ in 0 ..< 80 {
            let was = rival.body[0], heading = rival.dir
            let moved = rival.step(toward: fruit, rng: &rng) { c in c.x >= 0 && c.x < 20 && c.y >= 0 && c.y < 20 }
            #expect(moved)
            #expect(!(rival.dir.x == -heading.x && rival.dir.y == -heading.y))
            #expect(abs(rival.body[0].x - was.x) + abs(rival.body[0].y - was.y) == 1)
            #expect(rival.body.count == ArcadeRival.startLength)
            closest = min(closest, abs(rival.body[0].x - fruit.x) + abs(rival.body[0].y - fruit.y))
        }
        #expect(closest <= 1)
    }

    @Test
    func `A rival with nothing open in front of it dies`() {
        var rival = ArcadeRival(at: (4, 4), dir: (1, 0), tint: 1)
        var rng = SeededRNG(seed: 2)
        #expect(!rival.step(toward: (9, 9), rng: &rng) { _ in false })
    }

    @Test
    func `Battle's three start apart from one another, inside the sky`() {
        let pack = ArcadeRival.pack(cols: 36, skyRows: 37)
        #expect(pack.count == 3)
        #expect(Set(pack.map(\.tint)) == [0, 1, 2])
        let cells = pack.flatMap(\.body)
        #expect(Set(cells.map(ArcadeMaze.key)).count == cells.count)
        #expect(cells.allSatisfy { $0.x >= 0 && $0.x < 36 && $0.y >= 0 && $0.y < 37 })
    }

    // MARK: Power-ups

    @Test
    func `Hebi's four timed power-ups last as long as Hebi gave them, and every capsule has its mark`() {
        #expect(ArcadePower.speed.duration == 5)
        #expect(ArcadePower.ghost.duration == 6)
        #expect(ArcadePower.magnet.duration == 8)
        #expect(ArcadePower.slow.duration == 5)
        for power in ArcadePower.allCases {
            #expect(ArcadeSprite.pows[power] != nil, "\(power)")
        }
        #expect(Set(ArcadePower.cycle).isSuperset(of: [.speed, .ghost, .magnet, .slow]))
        #expect(!ArcadePower.cycle.contains(.charm))
        // A shot walks a capsule through every one and back to where it began.
        var power = ArcadePower.wide
        for _ in ArcadePower.cycle { power = power.next }
        #expect(power == .wide)
    }

    // MARK: The round

    private static let field = CGSize(width: 440, height: 956)

    private func round(atWave wave: Int) throws -> (ArcadeGame, Double) {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else {
            throw ArcadeTestError.noArcade
        }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        game.takeOver(startWave: wave)
        // The wave before it clears, then this one's formation arrives.
        var date = 1_000.0
        for _ in 0 ..< 60 {
            date += 1.0 / 30
            _ = game.advance(to: date)
        }
        return (game, date)
    }

    @Test
    func `A maze wave raises its walls for a player, and clear of where the ship starts`() throws {
        let (game, _) = try round(atWave: 3)
        let scene = game.scene
        #expect(!scene.walls.isEmpty)
        #expect(scene.rivals.isEmpty)
        #expect(game.timeLeft == nil)
        let lowest = scene.walls.map(\.y).max() ?? 0
        #expect(CGFloat(lowest + 1) * ArcadeSnake.cell < ArcadeRules.home(in: Self.field) - 40)
        #expect(scene.food.map { f in !scene.walls.contains { $0 == f } } ?? true)
    }

    @Test
    func `A battle wave brings three rivals, and a time attack starts its clock`() throws {
        let (battle, _) = try round(atWave: 6)
        #expect(battle.scene.rivals.count == 3)
        #expect(battle.scene.walls.isEmpty)
        let (timed, _) = try round(atWave: 8)
        let left = try #require(timed.timeLeft)
        #expect(left > ArcadeWave.limit - 3 && left <= ArcadeWave.limit)
    }

    @Test
    func `The backdrop's own round stays classic: no walls, no rivals, no clock`() throws {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeTestError.noArcade }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        var date = 1_000.0
        // Four minutes: the pilot's round loops its first four waves many times over.
        for _ in 0 ..< 7_200 {
            date += 1.0 / 30
            _ = game.advance(to: date)
            guard game.scene.walls.isEmpty, game.scene.rivals.isEmpty, game.timeLeft == nil else {
                Issue.record("the idle round left classic at \(date - 1_000) s")
                return
            }
        }
        #expect(!game.isOver)
        #expect(game.floats.isEmpty)
    }

    @Test
    func `A paused round does not move, and goes on from where it was`() throws {
        let (game, start) = try round(atWave: 2)
        game.isPaused = true
        let held = game.advance(to: start + 30)
        #expect(game.advance(to: start + 60) == held)
        game.isPaused = false
        let after = game.advance(to: start + 60 + 1.0 / 30)
        #expect(after > held && after - held < 0.1)
    }

    @Test
    func `A played round runs through every kind of wave without stopping`() throws {
        for wave in [3, 6, 8] {
            let (game, start) = try round(atWave: wave)
            var date = start
            for _ in 0 ..< 1_800 {
                date += 1.0 / 30
                _ = game.advance(to: date)
            }
            #expect(game.score >= 0)
            #expect(game.scene.snake.allSatisfy { $0.x >= 0 && $0.y >= 0 })
        }
    }
}

private enum ArcadeTestError: Error { case noArcade }
