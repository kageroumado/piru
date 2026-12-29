import SwiftUI

// MARK: - The round

/// One round, stepped by whoever draws it. The backdrop runs one with the
/// pilot flying (`idle`), and tapping the ship hands that same round over:
/// `takeOver()` gives it you from exactly where it was. Not observed: its
/// views read it every frame anyway, so observation would only add
/// bookkeeping. What they draw is a value, `scene`.
///
/// The round is one class across several files (`ArcadeGame+Field`,
/// `+Collisions`, `+Bosses`, `+Weapons`, `+Pilot`, `+Scene`), so its state is
/// internal to the module rather than private; only what is `private(set)` is
/// meant to be read outside it, and only this file changes it.
@MainActor
final class ArcadeGame {
    typealias Shot = ArcadeShot
    typealias Bomb = ArcadeBomb
    typealias Pow = ArcadePow
    typealias Burst = ArcadeBurst
    typealias Diver = ArcadeRules.Diver

    /// The field: the window the round fills. It follows the window
    /// (`resize(to:)`), so a fold, a turn or a resize carries the round on.
    private(set) var size: CGSize
    let arcade: SkinArcade

    /// The pilot is flying: the round cannot be lost, the fruit cannot be
    /// burst, waves loop through the first four, and rolls are free.
    private(set) var idle: Bool
    var clock = 0.0
    /// When you took the ship, on the round's clock.
    private(set) var startedAt = 0.0
    private(set) var score = 0
    /// The snake's risk multiplier: it climbs while the snake hunts you, holds
    /// while it is calm, and any hit drops it back to ×1. Every point is worth
    /// it, and a kill is worth the combo's on top.
    private(set) var multiplier = 1.0
    private(set) var peakMultiplier = 1.0
    private(set) var lives = 3
    private(set) var loops = 3
    /// The numbers this round is played by; set when you take over.
    private(set) var tuning = ArcadeTuning.standard
    var overAt: Double?
    var isOver: Bool { overAt != nil }
    var finished: Bool { overAt.map { clock - $0 > 2.6 } ?? false }

    var ship: CGPoint
    /// Where the finger is steering the ship, clamped to the playfield.
    var target: CGPoint {
        get { aim }
        set { aim = CGPoint(x: max(16, min(size.width - 16, newValue.x)), y: max(80, min(size.height - 50, newValue.y))) }
    }

    var aim: CGPoint
    /// 0 single, 1 three-way, 2 five-way.
    var wideLevel = 0
    var wingmen = 0
    /// A second Wingmen pickup shields them: each shield takes a hit first.
    var shields = 0
    /// 0 none, 1 a pair of rockets a second, 2 a pair every 0.6 s.
    var missileLevel = 0
    var missileCooldown = 0.0
    var rockets: [ArcadeRocket] = []
    /// How many enemies each shot passes through.
    var pierceLevel = 0
    /// 0 none, 1 two orbitals, 2 four.
    var orbitalLevel = 0
    var orbitalTick = 0.0
    /// Hits that cost a life but leave your power-ups (Plating).
    private(set) var plating = 0
    /// Capsules caught, for the every-so-many life.
    var pickupCount = 0
    /// Weapon power-ups held, oldest first (for `weaponSlots`).
    var weapons: [ArcadePower] = []
    /// Focus is held: the flight tightens, the spread narrows, the hitbox
    /// shows. (Slower movement is the input's side: it scales your drag.)
    var focused = false
    /// Bullets that have passed close by without hitting.
    private(set) var grazes = 0
    /// Bombs in hand; the Bomb capsule adds one, a life lost refills to the
    /// starting count.
    private(set) var bombsHeld = 2
    var bombAt = -9.0
    /// A hit that lands in this moment unless a bomb cancels it.
    private(set) var pendingHitAt: Double?
    /// What last hit the ship, for the game-over card, and when, for the flash.
    private(set) var lastHitBy: ArcadeCause?
    var hurtAt = -9.0
    var hitstopUntil = -1.0
    /// The ship's own bubble, in layers: each takes a hit that would have
    /// cost a life, and the power-ups with it.
    var shield = 0
    var laserUntil = -1.0
    var laserTick = 0.0
    var charmedUntil = -1.0
    var laserOn: Bool { clock < laserUntil }
    var charmed: Bool { clock < charmedUntil }
    // Hebi's timed power-ups (`ArcadePower`), each until its own moment.
    var speedUntil = -1.0
    var ghostUntil = -1.0
    var magnetUntil = -1.0
    var slowUntil = -1.0
    var ghost: Bool { clock < ghostUntil }
    /// Hebi's combo, counting what you shoot down.
    var combo = ArcadeCombo()
    var comboCount: Int { combo.live(at: clock) }
    var comboMultiplier: Double { ArcadeCombo.multiplier(for: comboCount) }
    /// Numbers floating up from where they were earned, for the HUD.
    private(set) var floats: [ArcadeFloat] = []
    /// Held still: nothing steps until it is let go.
    var isPaused = false
    /// The word a pickup flashes up, and when.
    var callout: (text: LocalizedStringResource, at: Double)?
    var invulnerableUntil = 0.0
    var rollStart = -9.0
    var cooldown = 0.0

    var formation: ArcadeFormation
    var nextFormationAt: Double?
    private(set) var wave = 1
    var formationTop: CGFloat { max(110, size.height * 0.14) }

    var mothership: ArcadeMothership?
    var nextMothershipAt = 16.0
    /// Bitjelly, the first boss in turn.
    var boss: ArcadeBoss?
    /// The Abductor, the second.
    var ufo: ArcadeUFO?
    /// Its tractor beam has the ship this step.
    var ufoLifting = false
    /// Ryūjin, the third.
    var dragon: ArcadeDragon?
    /// Orochi, the last.
    var hydra: ArcadeHydra?
    /// A boost is owed: set as every third wave is cleared, and waited on by
    /// whoever shows the choice. The round keeps running until it is taken,
    /// so the cabinet holds it meanwhile.
    private(set) var boostDue = false
    /// The last boss fell on the schedule's final wave: the round's run is
    /// cleared (it goes on into a second loop if the player chooses).
    var cleared = false
    /// Spell cards captured this round.
    var spellsCaptured = 0
    var shots: [Shot] = []
    var bombs: [Bomb] = []
    var divers: [Diver] = []
    /// Bitjelly's summons.
    var brood: [BroodJelly] = []
    var summons = 0
    /// How far a saucer's beam has lifted the ship off where you are steering it.
    var tractor: CGFloat = 0
    var raid: ArcadeRaid?
    var nextRaidAt = 7.0
    var nextDiveAt = 3.0
    var pows: [Pow] = []
    var bursts: [Burst] = []

    var snake: ArcadeSnake
    /// The fruit was shot: the snake hunts the ship and the invaders swarm.
    private(set) var hunting = false
    /// This run's snake's temperament, rolled as you take the ship (the
    /// backdrop's is plain).
    private(set) var mood = SnakeMood.plain
    /// When and where the fruit went up: the blast, the flash, the shake,
    /// and the red running down the snake all time from it.
    var egg: (at: Double, p: CGPoint, fruit: ArcadeFruit)?
    var snakeClock = 0.0
    /// When the fruit on the board was served; it ripens from then.
    var foodAt = 0.0
    /// Fruit eaten by the snake now on the board: Hebi's speed level, each
    /// one a little off the wait between its steps.
    var snakeSpeed = 0
    // Hebi's other modes, as waves (`ArcadeWave`): a maze's walls, a battle's
    // snakes, a time attack's deadline. All empty in the backdrop's round.
    var walls: [ArcadeSnake.Cell] = []
    var wallKeys: Set<Int> = []
    var rivals: [ArcadeRival] = []
    var deadline: Double?
    /// Seconds left on a time attack's clock, while one is running.
    var timeLeft: Double? { deadline.map { max(0, $0 - clock) } }

    // The pilot.
    var velocity = CGVector.zero
    var goal: CGPoint
    var decideAt = 0.0
    var focus: (() -> (x: CGFloat, y: CGFloat, vx: CGFloat)?)?
    var focusUntil = 0.0

    var rng: SeededRNG
    /// The boss card in play draws from this, reseeded as each card begins,
    /// so a card plays out the same way on every attempt and can be learned.
    var cardRNG = SeededRNG(seed: 0)

    var bossOut: Bool { boss != nil || ufo != nil || dragon != nil || hydra != nil }
    /// Which boss is up, if one is.
    var bossKind: ArcadeBossKind? {
        boss != nil ? .bitjelly : ufo != nil ? .abductor : dragon != nil ? .ryujin : hydra != nil ? .orochi : nil
    }

    var bossFurious: Bool { boss?.furious == true || ufo?.furious == true || dragon?.furious == true || hydra?.furious == true }
    /// While a boss is up the snake withdraws, so the fight can be read; it
    /// keeps its mood, and its hunt, for when it comes back.
    var snakeAway: Bool { bossOut && !idle }

    /// What the player has done this round, for the tutorial to watch.
    private(set) var tally = Tally()

    /// `seed` makes the round repeatable (the daily run); without one it is
    /// seeded from the time.
    init(size: CGSize, arcade: SkinArcade, time: Double, idle: Bool, seed: UInt64? = nil) {
        self.size = size
        self.arcade = arcade
        self.idle = idle
        timestep = ArcadeTimestep(startingAt: time)
        rng = SeededRNG(seed: seed ?? UInt64(bitPattern: Int64(time * 1_000)))
        let start = CGPoint(x: size.width / 2, y: ArcadeRules.home(in: size))
        ship = start
        aim = start
        goal = start
        formation = .wave(1, width: size.width, top: max(110, size.height * 0.14), rng: &rng)
        let cell = ArcadeSnake.cell
        snake = ArcadeSnake(cols: Int(size.width / cell), rows: Int(size.height / cell), skyRows: Int(size.height * 0.52 * 0.9 / cell))
        snake.placeFood(&rng)
    }

    func serveFood() {
        snake.placeFood(&rng, solid: wallKeys)
        foodAt = clock
    }

    /// The idle round becomes yours, from exactly where it was. `startWave`
    /// skips ahead to a wave, for a test or a recording, and `mood` names the
    /// snake's temperament rather than rolling it.
    func takeOver(tuning: ArcadeTuning = .standard, startWave: Int? = nil, mood: SnakeMood? = nil) {
        idle = false
        self.tuning = tuning
        self.mood = mood ?? SnakeMood.allCases[Int(rng.next() % UInt64(SnakeMood.allCases.count))]
        startedAt = clock
        score = 0
        multiplier = 1
        peakMultiplier = 1
        lives = tuning.lives
        loops = tuning.loops
        wideLevel = tuning.startWide
        wingmen = tuning.startWingmen
        shield = tuning.startShield
        shields = shield > 0 || tuning.escortShielded ? wingmen : 0
        missileLevel = tuning.startMissiles
        pierceLevel = tuning.startPierce
        orbitalLevel = tuning.startOrbitals
        plating = tuning.plating
        bombsHeld = tuning.bombs
        grazes = 0
        tally = Tally()
        boostDue = false
        cleared = false
        spellsCaptured = 0
        pendingHitAt = nil
        lastHitBy = nil
        pickupCount = 0
        weapons = [ArcadePower.wide, .missile, .pierce, .orbitals].filter { holds($0) }
        // What kind of snake this run has, said once.
        callout = self.mood == .plain ? nil : (self.mood.name, clock)
        aim = ship
        invulnerableUntil = clock + 1.5
        combo.drop()
        var startWave = startWave
        #if DEBUG
            // `-piruArcadeWave <n>` starts the round at wave n, and
            // `-piruArcadeBoss` at the first boss's, Bitjelly's, for recording a wave
            // without playing up to it. `-piruArcadeFury` is the boss with
            // five-way and both wingmen already on, so it arrives furious.
            let args = ProcessInfo.processInfo.arguments
            let fury = args.contains("-piruArcadeFury")
            if fury {
                wideLevel = 2
                wingmen = 2
            }
            if startWave == nil {
                startWave = args.contains("-piruArcadeBoss") || fury ? tuning.schedule.bossEvery : args.firstIndex(of: "-piruArcadeWave").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }
            }
        #endif
        if let startWave { skip(toWave: startWave) }
    }

    /// Clears the field so wave `n` comes in next.
    func skip(toWave n: Int) {
        guard n > 1 else { return }
        wave = n - 1
        for i in formation.members.indices { formation.members[i].alive = false }
        divers = []
        nextFormationAt = nil
    }

    /// The window changed: the round goes on at `new` as if it had been
    /// opened at it (`remap(from:)`). A size comparison until it does.
    func resize(to new: CGSize) {
        guard new != size, new.width > 0, new.height > 0 else { return }
        let old = size
        size = new
        let move = Self.mover(from: old, to: new)
        for i in floats.indices { floats[i].p = move(floats[i].p) }
        remap(from: old)
    }

    /// Takes over the round from a checkpoint: its numbers, its powers, and
    /// its wave coming in next.
    func resume(from c: Checkpoint) {
        takeOver(tuning: c.tuning, mood: c.mood)
        score = c.score
        lives = c.lives
        loops = c.loops
        bombsHeld = c.bombs
        plating = c.plating
        shield = c.shield
        wideLevel = c.wide
        wingmen = c.wingmen
        shields = c.shield > 0 ? c.wingmen : 0
        missileLevel = c.missiles
        pierceLevel = c.pierce
        orbitalLevel = c.orbitals
        multiplier = c.multiplier
        peakMultiplier = c.multiplier
        grazes = c.grazes
        cleared = c.cleared
        weapons = [ArcadePower.wide, .missile, .pierce, .orbitals].filter { holds($0) }
        skip(toWave: c.wave)
        callout = ("Wave \(c.wave)", clock)
    }

    // MARK: Controls

    /// 1942's loop: a second or so of flying through everything. The pilot's
    /// are free; yours are counted.
    func roll() {
        guard !isOver, clock - rollStart > 1.0 else { return }
        if !idle {
            guard loops > 0 || tuning.endlessRolls else { return }
            if !tuning.endlessRolls { loops -= 1 }
            PlatformHaptics.impact()
        }
        rollStart = clock
        tally.rolls += 1
        // Rolling inside a bubble thickens it.
        if shield > 0 { shield = min(tuning.shieldMax, shield + 1) }
    }

    var rolling: Bool { clock - rollStart < 1.0 }

    // MARK: Step

    /// A player's round steps in fixed ticks of 1/60 s whatever the frame
    /// rate, so the same seed and the same inputs play out the same way; the
    /// backdrop's steps in ticks of 1/30 s, the rate it is drawn at.
    static let tick = 1.0 / 60, idleTick = 1.0 / 30
    /// The fixed ticks owed to the frames drawn so far.
    private var timestep: ArcadeTimestep

    /// Steps the round up to `date` in whole ticks (``ArcadeTimestep``), so a
    /// slow frame rate (Low Power Mode draws at 15) plays at the right speed,
    /// and returns its clock.
    func advance(to date: Double) -> Double {
        let tick = idle ? Self.idleTick : Self.tick
        let steps = timestep.ticks(upTo: date, tick: tick, paused: isPaused)
        for _ in 0 ..< steps { step(tick) }
        return clock
    }

    func step(_ dt: Double) {
        clock += dt
        if !bursts.isEmpty {
            for i in bursts.indices { bursts[i].age += dt }
            bursts.removeAll { $0.age >= $0.life }
        }
        floats.removeAll { clock - $0.at > ArcadeFloat.life }
        // A hit holds everything for a beat, so it lands.
        guard !isOver, clock >= hitstopUntil else { return }
        if let at = pendingHitAt, clock - at > ArcadeRules.deathbombWindow + 0.06 {
            pendingHitAt = nil
            loseLife()
        }
        if hunting, !idle {
            multiplier = min(ArcadeRules.riskCap, multiplier + dt * ArcadeRules.riskRate * mood.riskRate)
            peakMultiplier = max(peakMultiplier, multiplier)
        }
        // Slow-mo: everyone else's clock runs slow. Yours, and your shots, do
        // not, and your laser's clock stands still meanwhile.
        let slowed = clock < slowUntil
        let theirs = slowed ? dt * tuning.slowPace : dt
        if slowed, laserOn { laserUntil += dt }
        if idle { pilot(dt) } else { moveShip(dt) }
        fire(dt)
        moveFormation(theirs)
        spawn()
        moveEnemies(theirs)
        moveProjectiles(dt, theirs: theirs)
        stepSnake(theirs)
        collide(dt)
    }

    func moveShip(_ dt: Double) {
        let was = ship
        defer { tally.travel += hypot(ship.x - was.x, ship.y - was.y) }
        let k = min(1, dt * 18)
        let next = CGPoint(x: ship.x + (aim.x - ship.x) * k, y: ship.y + (aim.y - tractor - ship.y) * k)
        ship = walls.isEmpty ? next : slide(from: ship, to: next)
    }

    func moveFormation(_ dt: Double) {
        // Cleared only once the divers are down too; one still out comes home.
        if formation.isCleared, !bossOut, !tuning.scripted {
            if nextFormationAt == nil {
                nextFormationAt = clock + 1.2
                endWave()
                wave += 1
                // Every third wave: plating is made good, and a boost is owed.
                if !idle, (wave - 1) % 3 == 0 {
                    plating = max(plating, tuning.plating)
                    boostDue = tuning.boosts
                }
                // The idle round loops the first four waves; the bosses wait for a player.
                if idle, wave > 4 { wave = 1 }
            }
            if let at = nextFormationAt, clock >= at {
                nextFormationAt = nil
                if let kind = ArcadeBossKind.on(wave: wave, schedule: tuning.schedule) {
                    arrive(kind)
                } else {
                    formation = .wave(wave, width: size.width, top: formationTop, rng: &rng)
                    beginWave()
                }
            }
            return
        }
        moveBoss(dt)
        moveUFO(dt)
        moveDragon(dt)
        moveHydra(dt)
        guard formation.hasPresent else { return }
        formation.step(dt, wave: wave, width: size.width, hurry: hunting ? 1.3 : 1)
        // Landed: it costs a life, and the formation goes back up.
        if let lowest = formation.lowestY, lowest > size.height - 90 {
            hurt(by: .landing)
            formation.origin.y = formationTop
        }
        let rate = (0.5 + 0.12 * Double(wave)) * (hunting ? 1.8 : 1) * tuning.enemyFire
        if rng.unit() < rate * dt {
            let present = formation.presentIndices
            let i = present[Int(rng.next() % UInt64(present.count))]
            bombs.append(Bomb(p: formation.center(i), v: CGVector(dx: 0, dy: ArcadeRules.bombSpeed)))
        }
        // Snipers aim: now and then a pair of kunai straight at you.
        if !idle {
            for i in formation.members.indices where formation.members[i].present && formation.members[i].alien == .sniper && rng.unit() < 0.3 * dt * tuning.enemyFire {
                let at = formation.center(i)
                let aim = atan2(ship.y - at.y, ship.x - at.x)
                bombs.append(Bomb(p: at, v: CGVector(dx: cos(aim - 0.05) * 200, dy: sin(aim - 0.05) * 200), orb: true, kind: .kunai, tint: 3))
                bombs.append(Bomb(p: at, v: CGVector(dx: cos(aim + 0.05) * 200, dy: sin(aim + 0.05) * 200), orb: true, kind: .kunai, tint: 3))
            }
        }
    }

    /// Hebi's other modes, for a player: the wave's kind sets the field.
    func beginWave() {
        guard !idle else { return }
        switch ArcadeWave.kind(of: wave, on: tuning.schedule) {
        case .classic, .boss:
            break
        case .maze:
            // The bar hangs well over the ship's home height, and its posts
            // stop short of it, so the ship starts every maze in the open.
            let row = Int((ArcadeRules.home(in: size) - 150) / ArcadeSnake.cell)
            walls = ArcadeMaze.walls(cols: snake.cols, row: row)
            wallKeys = Set(walls.map(ArcadeMaze.key))
            // A fruit, or the spot marked for the next, that a wall now covers.
            if let n = snake.nextFood, wallKeys.contains(ArcadeMaze.key(n)) { snake.nextFood = nil }
            if let f = snake.food, wallKeys.contains(ArcadeMaze.key(f)) { serveFood() }
            callout = ("Maze!", clock)
        case .battle:
            rivals = ArcadeRival.pack(cols: snake.cols, skyRows: snake.skyRows)
            callout = ("Rivals!", clock)
        case .timeAttack:
            deadline = clock + ArcadeWave.limit
            callout = ("Time attack!", clock)
        }
    }

    /// The wave is cleared: what was left on a time attack's clock is paid,
    /// and a maze's walls and a battle's snakes go with it.
    func endWave() {
        if let left = timeLeft, left >= 1 {
            let bonus = Int(left) * ArcadeWave.secondBonus
            gain(bonus)
            float("+\(bonus)", at: ship, color: arcade.pow)
            buzz(true)
        }
        deadline = nil
        for r in rivals { pop(r.head, arcade.star, big: true) }
        rivals = []
        walls = []
        wallKeys = []
    }

    /// Points earned, at the snake's risk multiplier.
    func gain(_ points: Int) {
        score += tuning.riskScoring ? Int((Double(points) * multiplier).rounded()) : points
    }

    func float(_ text: String, at p: CGPoint, color: Color) {
        guard !idle else { return }
        floats.append(ArcadeFloat(text: text, p: p, at: clock, color: color))
    }

    /// Something shot down. Hebi's combo counts it, and sets what it is worth.
    func award(_ points: Int, at p: CGPoint) {
        guard !idle, tuning.comboScoring else { gain(points); return }
        if combo.bump(at: clock) {
            float("×\(combo.multiplier.formatted(.number.precision(.fractionLength(0 ... 1))))", at: CGPoint(x: p.x, y: p.y - 14), color: arcade.pow)
            buzz(true)
        }
        gain(Int(Double(points) * combo.multiplier))
    }

    /// Boxed in, by its own body, a maze's wall or a rival: a burst where the
    /// head was, and a new snake drops in at the top, at its first pace, calm,
    /// with a fruit of its own. It hunts you again only when you burst another.
    func snakeCrashed(at: CGPoint) {
        snakeSpeed = 0
        for (color, reach, life) in [(arcade.snake, 18.0, 0.5), (arcade.star, 32.0, 0.7)] {
            bursts.append(Burst(p: at, age: 0, life: life, color: color, reach: reach))
        }
        // A vengeful snake stays set on you; only a Heart calms it.
        if hunting, mood != .vengeful {
            hunting = false
            egg = nil
            callout = ("Calm again!", clock)
        }
        if snake.food == nil { serveFood() }
    }

    /// The egg: the fruit is shot, and the snake turns on you. What it pays
    /// is Hebi's, by its kind, and a golden one leaves a capsule behind.
    func burstFruit(_ f: ArcadeSnake.Cell) {
        tally.fruits += 1
        hunting = true
        snake.food = nil
        let at = ArcadeSnake.center(f), fruit = snake.kind
        let points = fruit.points + (fruit == .boss ? ArcadeFruit.bossBonus : 0) + tuning.fruitBonus
        gain(points)
        float("+\(points)", at: at, color: fruit.color(arcade))
        if fruit == .golden {
            pows.append(Pow(p: at, kind: ArcadePower.random(&rng, charm: tuning.charmChance), born: clock))
        }
        egg = (clock, at, fruit)
        // Four rings of pixels on staggered reaches and lives, so it reads as
        // one blast opening outward rather than a pop.
        let juice = fruit.color(arcade)
        for (color, reach, life) in [(juice, 26.0, 0.5), (arcade.star, 48.0, 0.7), (arcade.raider, 72.0, 0.9), (juice, 100.0, 1.1)] {
            bursts.append(Burst(p: at, age: 0, life: life, color: color, reach: reach))
        }
        nextDiveAt = clock + 0.5
        buzz(true)
    }

    func collide(_ dt: Double) {
        if !rockets.isEmpty {
            for i in rockets.indices.reversed() where somethingNear(rockets[i].p, 10) {
                blast(at: rockets.remove(at: i).p)
            }
        }
        // Spent shots are closed over in place.
        var flying = 0
        for i in shots.indices {
            switch strike(shots[i].p) {
            case .none: break
            case .enemy where shots[i].pierce > 0:
                // Through it, and clear of it before the next frame's check.
                shots[i].pierce -= 1
                shots[i].p.y -= 16
            case .enemy, .stop: continue
            }
            if flying != i { shots[flying] = shots[i] }
            flying += 1
        }
        shots.removeLast(shots.count - flying)
        if laserOn, !rolling {
            laserTick -= dt
            if laserTick <= 0 {
                // Pierce sharpens the beam: it bites more often.
                laserTick = pierceLevel > 0 ? 0.045 : 0.06
                burnColumn()
            }
        }
        orbit(dt)

        // The snake eats whatever invader its head runs into, and grows
        // (not while it is away for a boss).
        let head = snakeAway ? CGPoint(x: -999, y: -999) : snake.head
        for m in formation.members.indices where formation.members[m].present && near(head, formation.center(m), 12, 10) {
            formation.members[m].alive = false
            if charmed { gain(formation.members[m].alien.points) }
            snake.growth += 2
            pop(formation.center(m), arcade.snake)
        }
        if let d = divers.firstIndex(where: { near(head, $0.p, 12, 10) }) {
            if charmed { gain(divers[d].alien.points) }
            snake.growth += 2
            pop(divers[d].p, arcade.snake)
            let gone = divers.remove(at: d)
            if gone.col >= 0 { formation.members[gone.col].alive = false }
        }
        if let j = brood.firstIndex(where: { $0.kind != .saucer && near(head, $0.p, 12, 10) }) {
            if charmed { gain(brood[j].kind.points) }
            snake.growth += 2
            pop(brood[j].p, arcade.snake)
            brood.remove(at: j)
        }

        // Touhou's rules for bullets: the ship is hit only at its core, the
        // wingmen are untouchable, and a bullet that passes close without
        // hitting grazes, once, for points.
        // Charmed, the snake is on your side all the way down: it swallows the
        // fire it passes through. Bullets that are gone are closed over in place.
        let cell = ArcadeSnake.cell
        let swallowing = charmed ? Set(snake.body.map { $0.x * 10_000 + $0.y }) : []
        var live = 0
        for i in bombs.indices {
            let b = bombs[i]
            // A maze's walls are cover: nothing of theirs gets through either.
            if !wallKeys.isEmpty, wallKeys.contains(ArcadeMaze.key((Int(b.p.x / cell), Int(b.p.y / cell)))) { continue }
            if charmed, swallowing.contains(Int(b.p.x / cell) * 10_000 + Int(b.p.y / cell)) { continue }
            // A ghost is not there to hit, or to graze.
            if !ghost {
                // The big ones are as big as they look.
                let hit: CGFloat = b.kind == .big ? 6 : 3.5
                let dx = b.p.x - ship.x, dy = b.p.y - ship.y
                if abs(dx) < hit, abs(dy) < hit {
                    hurt(by: bulletCause(b))
                    continue
                }
                if !b.grazed, !rolling, !idle, dx * dx + dy * dy < ArcadeRules.grazeReach * ArcadeRules.grazeReach {
                    bombs[i].grazed = true
                    grazes += 1
                    gain(ArcadeRules.grazePoints)
                    // Every hundred grazes, a bomb.
                    if grazes % ArcadeRules.grazesPerBomb == 0, bombsHeld < ArcadeRules.bombCap {
                        bombsHeld += 1
                        callout = ("Graze bomb!", clock)
                    }
                    bursts.append(Burst(p: CGPoint(x: (b.p.x + ship.x) / 2, y: (b.p.y + ship.y) / 2), age: 0, life: 0.25, color: arcade.star, reach: 6))
                }
            }
            if live != i { bombs[live] = bombs[i] }
            live += 1
        }
        bombs.removeLast(bombs.count - live)
        collideShip()

        if let i = pows.firstIndex(where: { near($0.p, ship, tuning.pickupReach, tuning.pickupReach) }) {
            tally.pickups.append(pows[i].kind)
            apply(pows[i].kind)
            // A capsule is a breather: a life for every `lifeEvery` caught
            // (every one, in the standard game), and always for the Heart.
            pickupCount += 1
            if pows[i].kind == .charm || pickupCount % max(1, tuning.lifeEvery) == 0 {
                lives = min(max(tuning.maxLives, tuning.lives), lives + 1)
            }
            pop(pows[i].p, arcade.pow, big: true)
            pop(ship, arcade.star, big: true)
            pows.remove(at: i)
            gain(1_000)
            buzz(true)
        }
    }

    /// Whether a weapon power-up is still doing anything.
    func holds(_ power: ArcadePower) -> Bool {
        switch power {
        case .wide: wideLevel > 0
        case .missile: missileLevel > 0
        case .pierce: pierceLevel > 0
        case .orbitals: orbitalLevel > 0
        case .laser: laserOn
        default: false
        }
    }

    /// Makes room for a weapon: with every slot full, the oldest goes.
    func take(_ power: ArcadePower) {
        guard power.isWeapon else { return }
        weapons.removeAll { !holds($0) || $0 == power }
        if tuning.weaponSlots > 0, weapons.count >= tuning.weaponSlots {
            switch weapons.removeFirst() {
            case .wide: wideLevel = 0
            case .missile: missileLevel = 0
            case .pierce: pierceLevel = 0
            case .orbitals: orbitalLevel = 0
            case .laser: laserUntil = -1
            default: break
            }
            bursts.append(Burst(p: ship, age: 0, life: 0.5, color: arcade.raider, reach: 26))
        }
        weapons.append(power)
    }

    /// A capsule of this kind, falling from above the ship.
    func drop(_ power: ArcadePower) {
        pows.append(Pow(p: CGPoint(x: min(size.width - 40, max(40, ship.x)), y: formationTop), kind: power, born: clock))
    }

    /// A power-up as if its capsule was caught, without the life and points.
    func grant(_ power: ArcadePower) {
        apply(power)
        boostDue = false
    }

    func grantPlating(_ n: Int) {
        plating += n
        callout = ("Plating!", clock)
        boostDue = false
    }

    /// Changes the numbers for the rest of the round.
    func retune(_ change: (inout ArcadeTuning) -> Void) {
        change(&tuning)
        boostDue = false
    }

    /// Past the ending: everything denser and faster for the second loop.
    func beginLoopTwo() {
        tuning.density *= 1.25
        tuning.bulletSpeed *= 1.1
        tuning.enemyFire *= 1.2
        callout = ("Loop 2!", clock)
    }

    func apply(_ power: ArcadePower) {
        take(power)
        switch power {
        case .wide:
            wideLevel = min(2, wideLevel + 1)
            callout = (wideLevel == 2 ? "Wider!" : "Wide!", clock)
        case .wingmen:
            // A second pickup shields the pair already flying.
            if wingmen == 2 {
                shields = 2
                callout = ("Shields!", clock)
            } else {
                wingmen = 2
                // Arriving inside your bubble (or armored), they are shielded.
                if shield > 0 || tuning.escortShielded { shields = 2 }
                callout = ("Wingmen!", clock)
            }
        case .shield:
            shield = min(tuning.shieldMax, shield + 1)
            // The bubble takes in whoever is flying with you.
            shields = max(shields, wingmen)
            callout = ("Shields!", clock)
        case .loop:
            loops = min(5, loops + 1)
            callout = ("Extra roll!", clock)
        case .missile:
            missileLevel = min(2, missileLevel + 1)
            callout = (missileLevel == 2 ? "More missiles!" : "Missiles!", clock)
        case .pierce:
            pierceLevel = min(2, pierceLevel + 1)
            callout = (pierceLevel == 2 ? "Deeper!" : "Piercing!", clock)
        case .orbitals:
            orbitalLevel = min(2, orbitalLevel + 1)
            callout = (orbitalLevel == 2 ? "More orbitals!" : "Orbitals!", clock)
        case .laser:
            laserUntil = max(laserUntil, clock) + tuning.laserSeconds
            callout = ("Laser!", clock)
        case .speed:
            speedUntil = max(speedUntil, clock) + (power.duration ?? 0)
            callout = ("Speed!", clock)
        case .ghost:
            ghostUntil = max(ghostUntil, clock) + (power.duration ?? 0)
            callout = ("Ghost!", clock)
        case .magnet:
            magnetUntil = max(magnetUntil, clock) + (power.duration ?? 0)
            callout = ("Magnet!", clock)
        case .slow:
            slowUntil = max(slowUntil, clock) + (power.duration ?? 0)
            callout = ("Slow-mo!", clock)
        case .charm:
            charmedUntil = max(charmedUntil, clock) + 10
            // A heart makes peace: the snake stops hunting you and gets a new
            // fruit, and only another burst fruit sets it on you again.
            hunting = false
            egg = nil
            if snake.food == nil { serveFood() }
            callout = ("Snake charmed!", clock)
        case .bomb:
            bombsHeld = min(ArcadeRules.bombCap, bombsHeld + 1)
            callout = ("Bomb +1!", clock)
        }
    }

    // MARK: Bombs

    /// Sets off a bomb: every bullet on the field turns into points, every
    /// enemy takes three hits, a boss takes 25, and you can't be hit for three
    /// seconds. Pressed within a moment of being hit, it cancels the hit (a
    /// deathbomb).
    func useBomb() {
        guard !idle, !isOver, !isPaused, bombsHeld > 0, clock - bombAt > 1 else { return }
        bombsHeld -= 1
        bombAt = clock
        spoilSpell()
        if pendingHitAt != nil {
            pendingHitAt = nil
            callout = ("Deathbomb!", clock)
        } else {
            callout = ("Bomb!", clock)
        }
        invulnerableUntil = max(invulnerableUntil, clock + 3)
        buzz(true)
        // Bullets to points.
        for b in bombs {
            gain(ArcadeRules.grazePoints)
            bursts.append(Burst(p: b.p, age: 0, life: 0.35, color: arcade.pow, reach: 5))
        }
        bombs.removeAll(keepingCapacity: true)
        for _ in 0 ..< 3 {
            for m in formation.presentIndices {
                damageMember(m, at: formation.center(m))
            }
            for d in divers.indices.reversed() {
                damageDiver(d, at: divers[d].p)
            }
            for j in brood.indices.reversed() {
                damageJelly(j, at: brood[j].p)
            }
            if let m = mothership { damageMothership(at: m.p) }
            if let r = raid { for k in 0 ..< 5 where r.alive[k] { damageRaider(k) } }
        }
        for i in rivals.indices.reversed() { killRival(i) }
        // A boss takes 25, down to what its card's timer still holds.
        if var b = boss, b.dyingAt == nil {
            b.hp = max(1, b.book.floor(of: b.maxHP, at: clock), b.hp - 25)
            b.flash = 0.2
            boss = b
        }
        if var u = ufo, u.dyingAt == nil {
            u.hp = max(1, u.book.floor(of: u.maxHP, at: clock), u.hp - 25)
            u.flash = 0.2
            u.curtain = nil
            ufo = u
        }
        if var d = dragon, d.dyingAt == nil {
            d.hp = max(1, d.book.floor(of: d.maxHP, at: clock), d.hp - 25)
            d.flash = 0.2
            dragon = d
        }
        if var h = hydra, h.dyingAt == nil {
            h.hp = max(1, h.book.floor(of: h.maxHP, at: clock), h.hp - 25)
            h.flash = 0.2
            h.slash = nil
            h.swallowBreaths()
            hydra = h
        }
    }

    /// Puts bullets on the field: a boss's orders for this step. The field
    /// holds only so many at once.
    func volley(_ bullets: [Bomb]) {
        guard bombs.count < ArcadeRules.bulletCap else { return }
        bombs += bullets
    }

    /// What a bullet was, for the game-over card.
    func bulletCause(_ b: Bomb) -> ArcadeCause {
        guard b.orb else { return .bomb }
        if boss != nil { return .bitjellyBullets }
        if ufo != nil { return .abductorBullets }
        if dragon != nil { return .ryujinStorm }
        if hydra != nil { return .orochiVenom }
        return .strayBullet
    }

    func hurt(by cause: ArcadeCause) {
        guard !isOver, clock >= invulnerableUntil, !rolling, !ghost else { return }
        lastHitBy = cause
        hurtAt = clock
        // A beat of stillness, so the hit lands.
        hitstopUntil = clock + 0.06
        // Any hit, even one the bubble takes, spoils the multiplier, and the
        // spell in play.
        multiplier = 1
        spoilSpell()
        // The bubble takes it: a layer gone, and a beat to get clear.
        if shield > 0 {
            shield -= 1
            invulnerableUntil = clock + 1
            bursts.append(Burst(p: ship, age: 0, life: 0.5, color: arcade.snake, reach: 24))
            buzz()
            return
        }
        // The idle round cannot lose, and nor can the trainer's invincible
        // ship; they only blink.
        guard !idle, !tuning.invincible else {
            invulnerableUntil = clock + 2
            pop(ship, arcade.star, big: true)
            return
        }
        // With a bomb in hand, a moment to cancel it (a deathbomb).
        if bombsHeld > 0 {
            guard pendingHitAt == nil else { return }
            pendingHitAt = clock
            invulnerableUntil = clock + ArcadeRules.deathbombWindow + 0.06
            buzz()
            return
        }
        loseLife()
    }

    func loseLife() {
        invulnerableUntil = clock + 2
        pop(ship, arcade.star, big: true)
        lives -= 1
        bombsHeld = max(bombsHeld, tuning.bombs)
        buzz()
        combo.drop()
        if lives <= 0 {
            overAt = clock
            return
        }
        // Plating: the life goes, the power-ups stay.
        if plating > 0 {
            plating -= 1
            callout = ("Plating held!", clock)
            return
        }
        // 1942's rule: a life lost takes the power-ups with it. Hebi's too.
        wideLevel = 0
        missileLevel = 0
        pierceLevel = 0
        orbitalLevel = 0
        weapons = []
        wingmen = 0
        shields = 0
        laserUntil = -1
        speedUntil = -1
        magnetUntil = -1
        slowUntil = -1
        loops = tuning.loops
    }
}
