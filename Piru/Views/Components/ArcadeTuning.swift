import Foundation

/// The numbers a round is played by, so difficulty, the hangar's upgrades,
/// run boosts and the trainer are all one thing: a different tuning. Nothing
/// in the round branches on "difficulty"; it reads these.
///
/// `.standard` is the round as Hebi's skin first shipped it, and what the
/// backdrop's pilot flies. A player's round starts from `.rush`.
nonisolated struct ArcadeTuning: Sendable, Equatable, Codable {
    var lives = 3
    /// Rolls you start with, and get back after losing a life.
    var loops = 3
    /// Seconds between volleys.
    var fireInterval = 0.2
    var laserSeconds = 6.0
    /// How close a falling capsule has to come to be picked up.
    var pickupReach: CGFloat = 22
    /// Enemy bombs and orbs: how often the formation drops them, and how fast
    /// everything that is fired at you flies.
    var enemyFire = 1.0
    var bulletSpeed = 1.0
    /// Diving speed.
    var diveSpeed = 1.0
    /// Seconds per snake step, as a multiple of the standard pace.
    var snakePace = 1.0
    var bossHealth = 1.0
    /// How thick bosses' patterns are: bullets per ring and spiral, as a multiple.
    var density = 1.0
    /// What you take off with.
    var startWide = 0
    var startWingmen = 0
    var startShield = 0
    var startMissiles = 0
    var startPierce = 0
    var startOrbitals = 0
    /// Every enemy fires a small spread as it dies (Lunatic).
    var revenge = false
    /// Hits that cost a life but not your power-ups; refilled to this every
    /// third wave.
    var plating = 0
    /// Bombs you start with, and are refilled to when a life is lost.
    var bombs = 2
    /// Missile blasts, as a multiple of their reach.
    var blastScale = 1.0
    /// The most shield layers the bubble holds.
    var shieldMax = 3
    /// Wingmen arrive already shielded.
    var escortShielded = false
    /// The chance a dropped capsule is the rare heart.
    var charmChance = 0.08
    /// Extra points for bursting the fruit.
    var fruitBonus = 0
    /// The trainer's switches: nothing costs a life, or rolls never run out.
    var invincible = false
    var endlessRolls = false
    /// The tutorial drives the round itself: no waves dealt, no raids, no
    /// mothership, no boosts. It deals what it teaches through the round's
    /// tutorial hooks.
    var scripted = false
    /// A boost is offered every third wave (the trainer turns this off).
    var boosts = false

    /// Every how many capsules one gives a life (the Heart always does), and
    /// the most lives you can hold.
    var lifeEvery = 1
    var maxLives = 9
    /// The most weapon power-ups (Wide, Missile, Pierce, Orbitals, Laser) held
    /// at once; a new one pushes out the oldest. 0 for no limit.
    var weaponSlots = 0
    /// What Slow-mo leaves of everyone else's pace. Hebi's own is two thirds
    /// (1.5 times the wait); Kurage Rush's Chrono, the same capsule, 40%.
    var slowPace = 1 / 1.5
    /// The two multipliers: the snake's risk on every point, Hebi's combo on
    /// kills. With both on, a kill is paid at their product.
    var riskScoring = true
    var comboScoring = true
    /// Which waves are whose: Hebi's own tens, or the Rush's sixes.
    var schedule = ArcadeWave.Schedule.hebi

    static let standard = ArcadeTuning()

    /// Kurage Rush's rules on top of the standard game: lives are scarce and
    /// firepower is chosen, so a run has stakes. Every player's round starts
    /// here.
    static let rush: ArcadeTuning = {
        var t = ArcadeTuning.standard
        t.lifeEvery = 5
        t.maxLives = 5
        t.weaponSlots = 3
        t.slowPace = 0.4
        t.schedule = .rush
        t.boosts = true
        return t
    }()
}
