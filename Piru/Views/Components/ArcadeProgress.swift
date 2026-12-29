import SwiftUI

// Everything outside a round: how hard it is, what the hangar has bought,
// the boosts offered between waves, and the coins that pay for it. All of it
// ends up as an `ArcadeTuning` handed to `takeOver`.

enum ArcadeDifficulty: String, CaseIterable, Codable, Identifiable {
    case easy
    case normal
    case hard
    case lunatic

    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .easy: "Easy"
        case .normal: "Normal"
        case .hard: "Hard"
        case .lunatic: "Lunatic"
        }
    }

    var blurb: LocalizedStringResource {
        switch self {
        case .easy: "Five lives, slower fire, a lazier snake."
        case .normal: "The arcade as it was made to play."
        case .hard: "Faster, meaner, and it pays half again."
        case .lunatic: "The top difficulty. Pays double."
        }
    }

    /// What a run pays in coins, as a multiple.
    var coinRate: Double {
        switch self {
        case .easy: 0.5
        case .normal: 1
        case .hard: 1.5
        case .lunatic: 2
        }
    }

    func apply(to t: inout ArcadeTuning) {
        switch self {
        case .easy:
            t.density = 0.7
            t.lives = 5
            t.enemyFire = 0.6
            t.bulletSpeed = 0.8
            t.diveSpeed = 0.85
            t.snakePace = 1.2
            t.bossHealth = 0.75
        case .normal:
            break
        case .hard:
            t.enemyFire = 1.4
            t.bulletSpeed = 1.15
            t.diveSpeed = 1.15
            t.snakePace = 0.85
            t.bossHealth = 1.3
            t.density = 1.25
        case .lunatic:
            t.enemyFire = 1.8
            t.bulletSpeed = 1.3
            t.diveSpeed = 1.3
            t.snakePace = 0.75
            t.bossHealth = 1.6
            t.density = 1.6
            t.revenge = true
        }
    }
}

/// The hangar: upgrades bought with coins that last from run to run.
enum ArcadeUpgrade: String, CaseIterable, Codable, Identifiable {
    case hull
    case plating
    case arsenal
    case rolls
    case trigger
    case laser
    case payload
    case capacity
    case magnet
    case lucky
    case bounty
    case wide
    case escort
    case armor
    case bubble

    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .hull: "Hull"
        case .plating: "Plating"
        case .arsenal: "Arsenal"
        case .rolls: "Rolls"
        case .trigger: "Trigger"
        case .laser: "Laser"
        case .payload: "Payload"
        case .capacity: "Capacity"
        case .magnet: "Magnet"
        case .lucky: "Lucky"
        case .bounty: "Bounty"
        case .wide: "Head start"
        case .escort: "Escort"
        case .armor: "Armored escort"
        case .bubble: "Bubble"
        }
    }

    var blurb: LocalizedStringResource {
        switch self {
        case .hull: "One more life to start with."
        case .plating: "A hit that keeps your power-ups. Refills every third wave."
        case .arsenal: "One more bomb to start with, and after every life."
        case .rolls: "One more roll, every life."
        case .trigger: "Fire a little faster."
        case .laser: "The laser lasts two seconds longer."
        case .payload: "Missile blasts reach a fifth further."
        case .capacity: "Your shield holds one more layer."
        case .magnet: "Catch capsules from further off."
        case .lucky: "The rare heart turns up more often."
        case .bounty: "Bursting the fruit pays 1,000 more."
        case .wide: "Take off with a three-way spread."
        case .escort: "Take off with both wingmen."
        case .armor: "Wingmen always arrive shielded."
        case .bubble: "Take off inside a shield."
        }
    }

    /// The price of each level, in order; its count is the most you can buy.
    var costs: [Int] {
        switch self {
        // The safety upgrades stop at one level each: past that, a run can't be lost.
        case .hull: [900]
        case .plating: [1_400]
        case .arsenal: [1_500]
        case .rolls: [600]
        case .trigger: [250, 600, 1_200]
        case .laser: [300, 800]
        case .payload: [400, 1_000]
        case .capacity: [500, 1_200]
        case .magnet: [200, 500]
        case .lucky: [350, 900]
        case .bounty: [250, 700]
        case .wide: [800]
        case .escort: [1_000]
        case .armor: [900]
        case .bubble: [700]
        }
    }

    /// The capsule that stands for it in the hangar's list.
    var sprite: ArcadePower {
        switch self {
        case .hull, .bubble, .capacity, .plating: .shield
        case .arsenal: .bomb
        case .rolls: .loop
        case .trigger, .wide: .wide
        case .laser: .laser
        case .payload: .missile
        case .magnet: .magnet
        case .lucky, .bounty: .charm
        case .escort, .armor: .wingmen
        }
    }

    func apply(level: Int, to t: inout ArcadeTuning) {
        guard level > 0 else { return }
        switch self {
        case .hull: t.lives += level
        case .plating: t.plating += level
        case .arsenal: t.bombs += level
        case .rolls: t.loops += level
        case .trigger: t.fireInterval *= pow(0.9, Double(level))
        case .laser: t.laserSeconds += 2 * Double(level)
        case .payload: t.blastScale += 0.2 * Double(level)
        case .capacity: t.shieldMax += level
        case .magnet: t.pickupReach += 10 * CGFloat(level)
        case .lucky: t.charmChance += 0.06 * Double(level)
        case .bounty: t.fruitBonus += 1_000 * level
        case .wide: t.startWide = max(t.startWide, 1)
        case .escort: t.startWingmen = 2
        case .armor: t.escortShielded = true
        case .bubble: t.startShield = max(t.startShield, 1)
        }
    }
}

/// One of three offered after every third wave. Each lasts the run.
enum ArcadeBoost: CaseIterable, Identifiable {
    case plating
    case shield
    case wide
    case wingmen
    case missile
    case pierce
    case orbitals
    case rolls
    case trigger
    case laser
    case magnet
    case snake

    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .plating: "Plating"
        case .shield: "Shield"
        case .wide: "Wider"
        case .wingmen: "Wingmen"
        case .missile: "Missiles"
        case .pierce: "Pierce"
        case .orbitals: "Orbitals"
        case .rolls: "Two rolls"
        case .trigger: "Quick trigger"
        case .laser: "Long laser"
        case .magnet: "Magnet"
        case .snake: "Sleepy snake"
        }
    }

    var blurb: LocalizedStringResource {
        switch self {
        case .plating: "Your next two hits keep your power-ups."
        case .shield: "A bubble that takes a hit."
        case .wide: "One more step of spread."
        case .wingmen: "Two ships on your flanks."
        case .missile: "Homing rockets that burst."
        case .pierce: "Shots go through their first enemy."
        case .orbitals: "Orbs that circle you and swat bullets."
        case .rolls: "Two more rolls now."
        case .trigger: "Fire 15% faster for the run."
        case .laser: "Lasers last three seconds longer."
        case .magnet: "Catch capsules from further off."
        case .snake: "The snake moves 15% slower."
        }
    }

    var sprite: ArcadePower {
        switch self {
        case .plating, .shield: .shield
        case .pierce: .pierce
        case .orbitals: .orbitals
        case .wide, .trigger: .wide
        case .wingmen: .wingmen
        case .missile: .missile
        case .rolls: .loop
        case .laser: .laser
        case .magnet: .magnet
        case .snake: .charm
        }
    }

    func apply(to round: ArcadeGame) {
        switch self {
        case .plating: round.grantPlating(2)
        case .shield: round.grant(.shield)
        case .wide: round.grant(.wide)
        case .wingmen: round.grant(.wingmen)
        case .missile: round.grant(.missile)
        case .pierce: round.grant(.pierce)
        case .orbitals: round.grant(.orbitals)
        case .rolls:
            round.grant(.loop)
            round.grant(.loop)
        case .trigger: round.retune { $0.fireInterval *= 0.85 }
        case .laser: round.retune { $0.laserSeconds += 3 }
        case .magnet: round.retune { $0.pickupReach += 12 }
        case .snake: round.retune { $0.snakePace *= 1.15 }
        }
    }

    static func offer(_ rng: inout SeededRNG) -> [ArcadeBoost] {
        var pool = allCases
        return (0 ..< 3).map { _ in pool.remove(at: Int(rng.next() % UInt64(pool.count))) }
    }
}

/// The trainer: practice any wave with any help, for nothing. No coins, no best.
struct ArcadeTrainer: Equatable {
    var wave = 6
    var invincible = true
    var endlessRolls = true
    var fullPower = true

    func apply(to t: inout ArcadeTuning) {
        t.invincible = invincible
        t.endlessRolls = endlessRolls
        t.boosts = false
        if fullPower {
            t.startWide = 2
            t.startWingmen = 2
            t.startShield = 3
            t.startMissiles = 2
            t.startOrbitals = 1
            t.weaponSlots = 0
        }
    }
}

/// How far the ship moves for a finger's travel.
enum ArcadeDragSpeed: String, CaseIterable, Codable, Identifiable {
    case slow
    case normal
    case fast

    var id: Self { self }

    var gain: CGFloat {
        switch self {
        case .slow: 0.9
        case .normal: 1.2
        case .fast: 1.6
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .slow: "Slow"
        case .normal: "Normal"
        case .fast: "Fast"
        }
    }
}

/// An assist: enemy bullets slowed. An assisted run pays coins but sets no
/// best, so the bests stay fair.
enum ArcadeBulletAssist: String, CaseIterable, Codable, Identifiable {
    case off
    case some
    case lots

    var id: Self { self }

    var speed: Double {
        switch self {
        case .off: 1
        case .some: 0.85
        case .lots: 0.7
        }
    }

    var name: String {
        switch self {
        case .off: "100%"
        case .some: "85%"
        case .lots: "70%"
        }
    }
}

/// What the arcade keeps between launches: coins, the hangar, the difficulty,
/// bests, and a run to pick back up. Read from the defaults the first time a
/// round is taken, never before.
@Observable @MainActor
final class ArcadeProfile {
    private struct Saved: Codable {
        var coins = 0
        var levels: [ArcadeUpgrade: Int] = [:]
        var difficulty = ArcadeDifficulty.normal
        var best: [ArcadeDifficulty: Int] = [:]
        var tutorialDone = false
        var cleared: [ArcadeDifficulty: Int] = [:]
        /// The best daily score, by date ("2026-09-30").
        var daily: [String: Int] = [:]
        var drag = ArcadeDragSpeed.normal
        var bullets = ArcadeBulletAssist.off

        init() {}

        // Written by hand so a profile saved before a field existed still
        // loads, with that field at its default.
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            coins = try c.decodeIfPresent(Int.self, forKey: .coins) ?? 0
            levels = try c.decodeIfPresent([ArcadeUpgrade: Int].self, forKey: .levels) ?? [:]
            difficulty = try c.decodeIfPresent(ArcadeDifficulty.self, forKey: .difficulty) ?? .normal
            best = try c.decodeIfPresent([ArcadeDifficulty: Int].self, forKey: .best) ?? [:]
            tutorialDone = try c.decodeIfPresent(Bool.self, forKey: .tutorialDone) ?? false
            cleared = try c.decodeIfPresent([ArcadeDifficulty: Int].self, forKey: .cleared) ?? [:]
            daily = try c.decodeIfPresent([String: Int].self, forKey: .daily) ?? [:]
            drag = try c.decodeIfPresent(ArcadeDragSpeed.self, forKey: .drag) ?? .normal
            bullets = try c.decodeIfPresent(ArcadeBulletAssist.self, forKey: .bullets) ?? .off
        }
    }

    private var saved: Saved {
        didSet { persist() }
    }

    private let defaults: UserDefaults
    /// Both stay on the device (`excludedSettingKeys` in the export tests says
    /// why); the best score is what a backup carries.
    nonisolated static let key = "arcadeProfile"
    nonisolated static let checkpointKey = "arcadeCheckpoint"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        hasCheckpoint = defaults.data(forKey: Self.checkpointKey) != nil
    }

    var coins: Int { saved.coins }

    var tutorialDone: Bool {
        get { saved.tutorialDone }
        set { saved.tutorialDone = newValue }
    }

    var difficulty: ArcadeDifficulty {
        get { saved.difficulty }
        set { saved.difficulty = newValue }
    }

    var drag: ArcadeDragSpeed {
        get { saved.drag }
        set { saved.drag = newValue }
    }

    var bullets: ArcadeBulletAssist {
        get { saved.bullets }
        set { saved.bullets = newValue }
    }

    func best(_ d: ArcadeDifficulty) -> Int {
        saved.best[d] ?? 0
    }

    /// How many times the run has been cleared on a difficulty.
    func clears(_ d: ArcadeDifficulty) -> Int {
        saved.cleared[d] ?? 0
    }

    func dailyBest(_ day: String) -> Int {
        saved.daily[day] ?? 0
    }

    func recordDaily(_ day: String, score: Int) {
        guard score > dailyBest(day) else { return }
        // Only the last fortnight is kept.
        var daily = saved.daily
        daily[day] = score
        for old in daily.keys.sorted().dropLast(14) { daily[old] = nil }
        saved.daily = daily
    }

    func recordClear(_ d: ArcadeDifficulty) {
        saved.cleared[d, default: 0] += 1
    }

    /// Clamped to what is on sale now, so a level bought when an upgrade went
    /// higher counts as its top.
    func level(_ u: ArcadeUpgrade) -> Int {
        min(saved.levels[u] ?? 0, u.costs.count)
    }

    /// The next level's price, or nil when it is maxed.
    func price(_ u: ArcadeUpgrade) -> Int? {
        let l = level(u)
        return l < u.costs.count ? u.costs[l] : nil
    }

    func buy(_ u: ArcadeUpgrade) {
        guard let price = price(u), saved.coins >= price else { return }
        saved.coins -= price
        saved.levels[u] = level(u) + 1
    }

    /// Banks a finished run. Returns the coins it paid.
    @discardableResult
    func bank(score: Int, wave: Int, difficulty: ArcadeDifficulty, keepBest: Bool = true) -> Int {
        let coins = Int((Double(score) / 100 + Double(wave) * 5) * difficulty.coinRate)
        saved.coins += coins
        if keepBest, score > best(difficulty) { saved.best[difficulty] = score }
        return coins
    }

    /// The tuning for a run: Kurage Rush's rules, the difficulty, then
    /// everything bought, then the bullet assist.
    func tuning() -> ArcadeTuning {
        var t = ArcadeTuning.rush
        saved.difficulty.apply(to: &t)
        for u in ArcadeUpgrade.allCases {
            u.apply(level: level(u), to: &t)
        }
        t.bulletSpeed *= saved.bullets.speed
        return t
    }

    /// A run closed mid-way, to pick back up.
    var checkpoint: ArcadeGame.Checkpoint? {
        get { defaults.data(forKey: Self.checkpointKey).flatMap { try? JSONDecoder().decode(ArcadeGame.Checkpoint.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.checkpointKey)
            } else {
                defaults.removeObject(forKey: Self.checkpointKey)
            }
            hasCheckpoint = newValue != nil
        }
    }

    private(set) var hasCheckpoint = false

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Tutorial

/// How to play: one lesson at a time, each dealt into a round that cannot be
/// lost and that nothing fires at, each waiting until you have done it.
@Observable @MainActor
final class ArcadeTutorial {
    enum Lesson: Int, CaseIterable {
        case fly
        case shoot
        case roll
        case capsule
        case fruit
        case heart
        case done

        var prompt: LocalizedStringResource {
            switch self {
            case .fly: "Drag anywhere to fly. The ship follows your finger from a little way off."
            case .shoot: "Your ship fires on its own. Shoot down the invaders!"
            case .roll: "Double-tap to roll: nothing can hit you while you spin. Hold another finger to focus: slower, tighter, hitbox showing."
            case .capsule: "Catch the capsule. Shoot it first and it turns into the next power-up."
            case .fruit: "The blinking square is the snake's fruit. Shoot it… if you dare."
            case .heart: "Now the snake hunts you! Catch the heart to calm it, or lead it into its own tail."
            case .done: "That's everything! The first boss waits on wave 6. Good luck."
            }
        }
    }

    private(set) var lesson = Lesson.fly
    /// When the current lesson started, on the round's clock, and what the
    /// tally was then, so each check counts only what happened since.
    @ObservationIgnored private var startedAt = 0.0
    @ObservationIgnored private var base = ArcadeGame.Tally()
    @ObservationIgnored private var passedAt: Double?
    @ObservationIgnored private var entered = false
    var finished: Bool { lesson == .done && passedAt != nil }
    /// A lesson just passed and the next is about to come: the check mark.
    private(set) var passing = false

    func update(_ round: ArcadeGame, clock: Double) {
        if !entered {
            entered = true
            startedAt = clock
            base = round.tally
            enter(lesson, round)
        }
        if let passedAt {
            // A beat to see the tick before the next lesson.
            guard clock - passedAt > 1.2, let next = Lesson(rawValue: lesson.rawValue + 1) else { return }
            self.passedAt = nil
            passing = false
            lesson = next
            entered = false
            return
        }
        if passed(round, clock: clock) {
            passedAt = clock
            passing = lesson != .done
            round.celebrate()
        }
    }

    private func enter(_ lesson: Lesson, _ round: ArcadeGame) {
        switch lesson {
        case .fly: round.clearField()
        case .shoot: round.dealFormation()
        case .capsule: round.drop(.wide)
        case .heart: round.drop(.charm)
        case .roll, .fruit, .done: break
        }
    }

    private func passed(_ round: ArcadeGame, clock: Double) -> Bool {
        let t = round.tally
        switch lesson {
        case .fly: return t.travel - base.travel > 260
        case .shoot: return round.formationCleared
        case .roll: return t.rolls > base.rolls
        case .capsule:
            // Missed it: another comes.
            if t.pickups.count == base.pickups.count, round.capsulesFalling == 0 { round.drop(.wide) }
            return t.pickups.count > base.pickups.count
        // Burst it already, in an earlier lesson? Then the snake is hunting
        // and there is no fruit left to shoot: that counts.
        case .fruit: return t.fruits > base.fruits || round.hunting
        case .heart:
            // Calm again by a crash counts as well as the heart.
            if !round.hunting { return true }
            if !t.pickups.dropFirst(base.pickups.count).contains(.charm), round.capsulesFalling == 0 { round.drop(.charm) }
            return t.pickups.dropFirst(base.pickups.count).contains(.charm)
        case .done: return clock - startedAt > 4
        }
    }

    /// Which lesson of how many, for the banner.
    var progress: (Int, Int) { (lesson.rawValue + 1, Lesson.allCases.count - 1) }
}
