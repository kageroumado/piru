import SwiftUI

// MARK: - The round

/// One round, stepped by whoever draws it. The backdrop runs one with the
/// pilot flying (`idle`), and tapping the ship hands that same round over:
/// `takeOver()` gives it you from exactly where it was. Not observed: its
/// views read it every frame anyway, so observation would only add
/// bookkeeping. What they draw is a value, `scene`.
///
/// The round is one class across several files (`ArcadeGame+Bosses`,
/// `+Weapons`, `+Pilot`), so its state is internal to the module rather
/// than private; only what is `private(set)` is meant to be read outside it.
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
    var lastDate: Double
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

    /// `seed` makes the round repeatable (the daily run); without one it is
    /// seeded from the time.
    init(size: CGSize, arcade: SkinArcade, time: Double, idle: Bool, seed: UInt64? = nil) {
        self.size = size
        self.arcade = arcade
        self.idle = idle
        lastDate = time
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

    // MARK: Checkpoints

    /// Where a run stands as a wave begins: enough to rebuild it there if the
    /// app is closed.
    struct Checkpoint: Codable, Equatable {
        var wave: Int
        var score: Int
        var lives: Int
        var loops: Int
        var bombs: Int
        var plating: Int
        var shield: Int
        var wide: Int
        var wingmen: Int
        var missiles: Int
        var pierce: Int
        var orbitals: Int
        var multiplier: Double
        var grazes: Int
        var cleared: Bool
        var mood: SnakeMood
        var tuning: ArcadeTuning
    }

    var checkpoint: Checkpoint {
        Checkpoint(
            wave: wave, score: score, lives: lives, loops: loops, bombs: bombsHeld, plating: plating, shield: shield,
            wide: wideLevel, wingmen: wingmen, missiles: missileLevel, pierce: pierceLevel, orbitals: orbitalLevel,
            multiplier: multiplier, grazes: grazes, cleared: cleared, mood: mood, tuning: tuning,
        )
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

    // MARK: Tutorial

    /// What the player has done this round, for the tutorial to watch.
    struct Tally {
        var rolls = 0
        var fruits = 0
        var pickups: [ArcadePower] = []
        /// Points the ship has flown.
        var travel: CGFloat = 0
    }

    private(set) var tally = Tally()
    var formationCleared: Bool { formation.isCleared }
    var capsulesFalling: Int { pows.count }

    /// Nothing on the field but you and the snake.
    func clearField() {
        for i in formation.members.indices { formation.members[i].alive = false }
        divers = []
        bombs = []
    }

    /// A lesson passed: a sparkle round the ship.
    func celebrate() {
        bursts.append(Burst(p: ship, age: 0, life: 0.7, color: arcade.pow, reach: 36))
        buzz(true)
    }

    /// Clears the field and deals the first formation.
    func dealFormation() {
        divers = []
        formation = .wave(1, width: size.width, top: formationTop, rng: &rng)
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
    /// Time owed that did not make a whole tick.
    var pending = 0.0

    /// Steps the round up to `date` in whole ticks, so a slow frame rate (Low
    /// Power Mode draws at 15) plays at the right speed, and returns its
    /// clock. A gap after the app was away is capped, not replayed.
    ///
    /// A frame that lands within a quarter tick of a whole number of ticks
    /// takes exactly that many and owes nothing: a display's frames are a
    /// hair long or short of a sixtieth, and a remainder carried between them
    /// would make one frame take no step and the next take two.
    func advance(to date: Double) -> Double {
        pending += min(0.25, max(0, date - lastDate))
        lastDate = date
        guard !isPaused else {
            pending = 0
            return clock
        }
        let tick = idle ? Self.idleTick : Self.tick
        let owed = pending / tick, whole = owed.rounded()
        let steps: Int
        if abs(owed - whole) < 0.25 {
            steps = Int(whole)
            pending = 0
        } else {
            steps = Int(owed)
            pending -= Double(steps) * tick
        }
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

    var wingmanSpots: ArcadeSpots {
        let wide: CGFloat = focused ? 13 : 26
        var spots = ArcadeSpots()
        if wingmen > 0 { spots.append(CGPoint(x: ship.x - wide, y: ship.y + 8)) }
        if wingmen > 1 { spots.append(CGPoint(x: ship.x + wide, y: ship.y + 8)) }
        return spots
    }

    /// Every muzzle in the flight: the nose, then each wingman's. Wingmen fly
    /// your gun, so whatever the ship fires, they fire too.
    var guns: ArcadeSpots {
        var spots = ArcadeSpots()
        spots.append(CGPoint(x: ship.x, y: ship.y - 10))
        for wing in wingmanSpots { spots.append(CGPoint(x: wing.x, y: wing.y - 6)) }
        return spots
    }

    /// How much wider Wide makes the laser, on each side.
    var beamReach: CGFloat { CGFloat(wideLevel) * 8 }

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

    /// Bitjelly's bell, for hits: its sprite is 14 cells by 9 at 3.9 units.
    func bossHit(_ p: CGPoint, pad: CGFloat = 0) -> Bool {
        guard let b = boss, b.dyingAt == nil else { return false }
        return near(p, CGPoint(x: b.p.x, y: b.p.y - 2), 27 * ArcadeBoss.scale + pad, 18 * ArcadeBoss.scale + pad)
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

    // MARK: Drawing

    /// Where the raiders still flying are.
    var raiderSpots: ArcadeSpots {
        var spots = ArcadeSpots()
        guard let raid else { return spots }
        for k in 0 ..< 5 where raid.alive[k] { spots.append(raiderPosition(raid, k).0) }
        return spots
    }

    /// This frame, as a value the canvas can take off the main actor.
    var scene: ArcadeScene {
        ArcadeScene(
            arcade: arcade, size: size, clock: clock, top: formationTop, idle: idle, isOver: isOver,
            snake: snakeAway ? [] : snake.body, food: snakeAway ? nil : snake.food, fruit: snake.kind, fruitHits: snake.hitsLeft, nextFood: snake.nextFood, nextFruit: snake.nextKind,
            foodAt: foodAt, egg: egg, charmedUntil: charmedUntil, mood: mood, walls: walls, rivals: rivals,
            formation: formation, divers: divers,
            brood: brood, mothership: mothership,
            raiders: raiderSpots,
            pows: pows, shots: shots, rockets: rockets, missileLevel: missileLevel, pierceLevel: pierceLevel, orbitals: orbitalSpots,
            focused: focused && !idle, hurtAt: hurtAt, bombAt: bombAt, pendingHit: pendingHitAt != nil,
            bombs: bombs, bursts: bursts, boss: boss, ufo: ufo, dragon: dragon, hydra: hydra, spellActive: spellShow?.name != nil,
            ship: ship, wingmen: wingmanSpots, shields: shields, shield: shield, rollStart: rollStart,
            invulnerableUntil: invulnerableUntil, laserUntil: laserUntil, laserSeconds: tuning.laserSeconds, wideLevel: wideLevel, beams: guns, beamReach: beamReach,
            speedUntil: speedUntil, ghostUntil: ghostUntil, magnetUntil: magnetUntil, slowUntil: slowUntil,
        )
    }
}
