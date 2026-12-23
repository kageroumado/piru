import SwiftUI

// MARK: - Cabinet

/// Hebi's round. Behind every screen the backdrop plays one with the pilot
/// flying (`idle`); tap its ship and that same round is yours: the app dims,
/// the ship follows your finger and fires on its own, and everything goes on
/// from exactly where it was. Shoot the snake's fruit and it stops chasing
/// fruit and starts hunting you, and the invaders come down in a swarm.
///
/// One round at a time: the idle one is stepped by whichever backdrop is on
/// screen, so it carries on across screens, and while you play it is the
/// overlay's and the backdrop draws only its sky.
///
/// The cabinet is also the machine round the round, the part of Kurage Rush
/// that is not a rule of play: the pause menu with its difficulty, hangar,
/// trainer and daily run, the boost between waves, the cards a run ends on,
/// and the run it picks back up. None of that exists until a round is taken:
/// the profile is read from the defaults on the first tap of the ship.
@Observable @MainActor
final class ArcadeCabinet {
    static let shared = ArcadeCabinet(defaults: .standard)

    /// What is laid over the round, holding it still.
    enum Card: Equatable {
        case menu
        case hangar
        case trainer
        case over
    }

    /// How a run ended, for the card.
    struct Outcome {
        var score = 0
        var coins = 0
        var wasBest = false
        var cleared = false
        var training = false
        /// What ended it, when something did.
        var cause: LocalizedStringResource?
        /// The daily run's result as a line to share.
        var share: String?
    }

    private(set) var isPlaying = false
    private(set) var best: Int
    private(set) var card: Card?
    /// The three boosts on offer while a round waits for a pick.
    private(set) var offer: [ArcadeBoost] = []
    /// The run was cleared: the victory card is up, and the round waits.
    private(set) var victory = false
    /// A trainer run or the tutorial: it pays nothing and sets no best.
    private(set) var training = false
    /// Today's daily run: everyone's seed and loadout are the same.
    private(set) var daily = false
    private(set) var tutorial: ArcadeTutorial?
    private(set) var outcome = Outcome()
    var trainer = ArcadeTrainer()

    /// The round in play; set and cleared with `isPlaying`.
    @ObservationIgnored private(set) var game: ArcadeGame?
    /// The round the backdrop plays, made on first sight of the arcade skin.
    @ObservationIgnored private var idle: ArcadeGame?
    /// The window the backdrops fill, measured at the root.
    @ObservationIgnored var windowSize: CGSize = .zero
    @ObservationIgnored private var loadedProfile: ArcadeProfile?
    /// This run had the bullet assist on: it pays, but sets no best.
    @ObservationIgnored private var assisted = false
    @ObservationIgnored private var victoryShown = false
    /// The run in the cabinet has been banked: its card is up, or behind the hangar.
    @ObservationIgnored private var ended = false
    /// The wave the last checkpoint was taken on, so each is saved once.
    @ObservationIgnored private var savedWave = 0
    @ObservationIgnored private var rng = SeededRNG(seed: UInt64(Date.now.timeIntervalSince1970 * 1_000))
    #if DEBUG
        @ObservationIgnored private var autoPlayed = false
    #endif

    private let defaults: UserDefaults
    /// Backed up with the other settings (`ExportedSettings`).
    nonisolated static let bestKey = "arcadeBestScore"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        best = defaults.integer(forKey: Self.bestKey)
    }

    /// Coins, the hangar, the difficulty and the bests. Read on first use,
    /// which is the first round taken: the backdrop never asks for it.
    var profile: ArcadeProfile {
        if let loadedProfile { return loadedProfile }
        let profile = ArcadeProfile(defaults: defaults)
        loadedProfile = profile
        return profile
    }

    /// Every touch-down in the window. One on the backdrop's ship starts a
    /// round; anywhere else, nothing.
    func touched(at point: CGPoint, reduceMotion: Bool) {
        let skins = SkinStore.shared
        guard !isPlaying, !reduceMotion, windowSize.width > 0, skins.decorationsEnabled,
              case .arcade? = skins.current.decorations?.scene,
              // Not under a sheet: the round draws beneath it, and a sheet's
              // backdrop is inset, so its ship is not where this one looks.
              !Self.sheetIsUp
        else { return }
        guard let round = idle, round.size == windowSize,
              hypot(point.x - round.ship.x, point.y - round.ship.y) < 30 else { return }
        open(round)
        PlatformHaptics.impact()
    }

    /// Anything presented over the app — the navigator's sheets, the launch
    /// notices, the system's — as UIKit sees it, which is the one place all
    /// of them show up.
    private static var sheetIsUp: Bool {
        #if canImport(UIKit)
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
        #else
            return !AppNavigator.shared.sheetStack.isEmpty
        #endif
    }

    /// The idle round, stepped to `date`, as a frame to draw: nil while a
    /// round is in play, before the window is measured, or off the arcade skin.
    /// Stepping it twice for one date is a no-op, so two backdrops on screen
    /// at once do not play it at double speed.
    func idleScene(at date: Double) -> ArcadeScene? {
        guard !isPlaying, windowSize.width > 0,
              case let .arcade(arcade)? = SkinStore.shared.current.decorations?.scene
        else { return nil }
        if idle?.size != windowSize {
            idle = ArcadeGame(size: windowSize, arcade: arcade, time: date, idle: true)
        }
        guard let idle else { return nil }
        _ = idle.advance(to: date)
        #if DEBUG
            // `-piruArcadePlay` takes the ship a few seconds after launch, for
            // recording a round on a simulator, where nothing can tap it.
            // `-piruArcadeTrain <wave>` makes that a trainer run at a wave, and
            // `-piruArcadeCard menu|hangar|trainer` opens it on a card.
            let args = ProcessInfo.processInfo.arguments
            if !autoPlayed, args.contains("-piruArcadePlay") {
                autoPlayed = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard !isPlaying, let round = self.idle else { return }
                    open(round)
                    if let i = args.firstIndex(of: "-piruArcadeTrain"), args.indices.contains(i + 1), let wave = Int(args[i + 1]) {
                        trainer.wave = wave
                        train()
                    }
                    if let i = args.firstIndex(of: "-piruArcadeCard"), args.indices.contains(i + 1) {
                        show(["menu": .menu, "hangar": .hangar, "trainer": .trainer][args[i + 1]] ?? .menu)
                    }
                }
            }
        #endif
        return idle.scene
    }

    // MARK: Runs

    /// The backdrop's round becomes the player's: the run that was closed
    /// mid-way if there is one, a new one otherwise.
    private func open(_ round: ArcadeGame) {
        game = round
        idle = nil
        isPlaying = true
        if let checkpoint = profile.checkpoint {
            reset()
            round.resume(from: checkpoint)
            savedWave = checkpoint.wave
            victoryShown = checkpoint.cleared
            assisted = profile.bullets != .off
        } else {
            start(tuning: profile.tuning(), on: round)
            assisted = profile.bullets != .off
        }
    }

    private func reset() {
        card = nil
        offer = []
        victory = false
        victoryShown = false
        training = false
        daily = false
        assisted = false
        tutorial = nil
        savedWave = 0
        ended = false
        outcome = Outcome()
    }

    private func start(tuning: ArcadeTuning, wave: Int = 1, on round: ArcadeGame) {
        reset()
        round.takeOver(tuning: tuning)
        round.skip(toWave: wave)
    }

    /// A round of its own for a run that does not go on from the one on
    /// screen: the same field, the pilot's until it is taken a line later.
    private func fresh(seed: UInt64? = nil) -> ArcadeGame? {
        guard let game else { return nil }
        let round = ArcadeGame(size: game.size, arcade: game.arcade, time: Date.now.timeIntervalSinceReferenceDate, idle: true, seed: seed)
        self.game = round
        return round
    }

    /// A new run on the chosen difficulty with what the hangar has bought.
    /// Whatever run was in play is banked first.
    func newRun() {
        bankIfRunning()
        guard let round = fresh() else { return }
        start(tuning: profile.tuning(), on: round)
        assisted = profile.bullets != .off
    }

    /// Today's seed, the same for everyone: the date in the device's calendar.
    static var today: String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The daily run: a fresh round from today's seed, on Normal with none of
    /// the hangar, so every score is comparable.
    func playDaily() {
        bankIfRunning()
        let seed = Self.today.utf8.reduce(UInt64(1_469_598_103_934_665_603)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        guard let round = fresh(seed: seed) else { return }
        var tuning = ArcadeTuning.rush
        ArcadeDifficulty.normal.apply(to: &tuning)
        start(tuning: tuning, on: round)
        daily = true
    }

    func train() {
        bankIfRunning()
        guard let round = fresh() else { return }
        var tuning = ArcadeTuning.rush
        profile.difficulty.apply(to: &tuning)
        trainer.apply(to: &tuning)
        start(tuning: tuning, wave: trainer.wave, on: round)
        training = true
    }

    /// How to play: a round that cannot be lost, with nothing firing at you,
    /// driven lesson by lesson.
    func learn() {
        bankIfRunning()
        guard let round = fresh() else { return }
        var tuning = ArcadeTuning.rush
        tuning.invincible = true
        tuning.endlessRolls = true
        tuning.enemyFire = 0
        tuning.scripted = true
        tuning.boosts = false
        start(tuning: tuning, on: round)
        training = true
        tutorial = ArcadeTutorial()
    }

    // MARK: The frame

    /// The round in play, stepped to `date`, with everything the machine does
    /// between steps: the boost on offer, the wave's checkpoint, the lesson,
    /// the cards. Returns the round's clock.
    func step(to date: Double) -> Double {
        guard let game else { return 0 }
        // A fold, a turn or a resize carries the round on into the new window,
        // paused or not: only a comparison, until the window changes.
        if windowSize.width > 0, game.size != windowSize { game.resize(to: windowSize) }
        game.isPaused = card != nil || !offer.isEmpty || victory
        if game.isPaused { game.focused = false }
        let clock = game.advance(to: date)
        guard card == nil else { return clock }
        if let tutorial {
            tutorial.update(game, clock: clock)
            if tutorial.finished {
                profile.tutorialDone = true
                newRun()
                return clock
            }
        }
        if game.boostDue, offer.isEmpty {
            offer = ArcadeBoost.offer(&rng)
        }
        // A checkpoint as each wave begins (real runs only).
        if !training, !daily, game.wave != savedWave, !game.isOver {
            savedWave = game.wave
            profile.checkpoint = game.checkpoint
        }
        if game.cleared, !victoryShown, !training {
            victoryShown = true
            victory = true
            profile.recordClear(profile.difficulty)
            PlatformHaptics.success()
        }
        if game.finished { end() }
        return clock
    }

    func show(_ card: Card) {
        guard isPlaying else { return }
        self.card = card
    }

    /// Back from a card: from the hangar and the trainer to the card they
    /// were opened from, from the menu to the round.
    func back() {
        switch card {
        case .hangar, .trainer: card = ended ? .over : .menu
        case .menu: card = nil
        case .over, nil: break
        }
    }

    func pick(_ boost: ArcadeBoost) {
        guard let game else { return }
        boost.apply(to: game)
        offer = []
        PlatformHaptics.success()
    }

    /// Past the victory card into the second loop, the same run.
    func continueLoop() {
        game?.beginLoopTwo()
        victory = false
    }

    /// Ends the run on the victory card, banked as a clear.
    func finishCleared() {
        victory = false
        end()
    }

    // MARK: Ending

    /// The run is over, one way or the other: it is banked, and its card goes up.
    private func end() {
        guard let game, !ended else { return }
        bank(game)
        offer = []
        victory = false
        tutorial = nil
        card = .over
    }

    private func bankIfRunning() {
        guard let game, !ended else { return }
        bank(game)
    }

    /// Coins, bests and the card's numbers for a run that has stopped.
    private func bank(_ game: ArcadeGame) {
        ended = true
        // Nothing to pick back up.
        profile.checkpoint = nil
        var outcome = Outcome(score: game.score, cleared: game.cleared && !training, training: training, cause: game.isOver ? game.lastHitBy?.name : nil)
        if training {
            outcome.coins = 0
        } else if daily {
            outcome.wasBest = game.score > 0 && game.score > profile.dailyBest(Self.today)
            profile.recordDaily(Self.today, score: game.score)
            outcome.coins = profile.bank(score: game.score, wave: game.wave, difficulty: .normal, keepBest: false)
            outcome.share = Self.shareLine(game)
        } else {
            outcome.wasBest = !assisted && game.score > 0 && game.score > profile.best(profile.difficulty)
            outcome.coins = profile.bank(score: game.score, wave: game.wave, difficulty: profile.difficulty, keepBest: !assisted)
            if !assisted, game.score > best {
                best = game.score
                defaults.set(best, forKey: Self.bestKey)
            }
        }
        self.outcome = outcome
    }

    /// The daily's result as text to post: one line of numbers anyone can
    /// compare, in symbols rather than words so it reads in any language.
    static func shareLine(_ game: ArcadeGame) -> String {
        let score = game.score.formatted(.number)
        return """
        Hebi \(today)
        🌊 \(game.wave)   ✦ \(game.spellsCaptured)   💫 \(game.grazes)
        🐍 ×\(String(format: "%.1f", game.peakMultiplier))   ⭐ \(score)\(game.cleared ? "   🏆" : "")
        """
    }

    /// Closes the cabinet: the run in play is banked, and the backdrop gets a
    /// round of its own again on its next frame.
    func leave() {
        bankIfRunning()
        game?.focused = false
        game = nil
        isPlaying = false
        reset()
        // Nothing of the machine outlives the round: the profile is read
        // again from the defaults the next time the ship is taken.
        loadedProfile = nil
        #if DEBUG
            if let pacing = ArcadePacing.shared {
                print("ArcadePacing: \(pacing.line)")
                pacing.reset()
            }
        #endif
    }
}

extension View {
    /// The arcade cabinet over the whole app. Attached once at the root, after
    /// ``tapTrail()``, which reports the touches that start a round.
    func arcadeCabinet() -> some View {
        modifier(ArcadeCabinetLayer())
    }
}

private struct ArcadeCabinetLayer: ViewModifier {
    @State private var cabinet = ArcadeCabinet.shared

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear
                    .ignoresSafeArea()
                    // A proxy's size leaves out the safe area even here; the
                    // backdrops it must match do not.
                    .onGeometryChange(for: CGSize.self) { proxy in
                        let inset = proxy.safeAreaInsets
                        return CGSize(width: proxy.size.width + inset.leading + inset.trailing, height: proxy.size.height + inset.top + inset.bottom)
                    } action: { cabinet.windowSize = $0 }
            }
            .overlay {
                if cabinet.isPlaying {
                    ArcadePlayView(cabinet: cabinet)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: cabinet.isPlaying)
    }
}

// MARK: - Play view

private struct ArcadePlayView: View {
    let cabinet: ArcadeCabinet

    @State private var skins = SkinStore.shared
    /// Where the finger went down and where the ship was aiming then: the ship
    /// moves by the finger's travel, so it never hides under the finger.
    /// A resize starts it over too (`field`), as its points are the old window's.
    @State private var grab: (touch: CGPoint, target: CGPoint, gain: CGFloat, field: CGSize)?
    @State private var lastDown = 0.0
    /// Resolved once: the face lookup goes through UIKit and the HUD is
    /// rebuilt every frame.
    @State private var hudFont = ArcadeType.label(size: 10)
    #if canImport(UIKit)
        /// The display's frames, at 60 a second: see ``ArcadeFrameClock``.
        @State private var frames = ArcadeFrameClock()
    #endif
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            #if canImport(UIKit)
                if Self.usesTimeline {
                    timeline
                } else {
                    // Reading the clock's date is what redraws this, once a frame.
                    frame(at: frames.date)
                        .onAppear { frames.start() }
                        .onDisappear { frames.stop() }
                }
            #else
                timeline
            #endif
        }
        // Away from the app, the round waits on its menu.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, cabinet.card == nil, cabinet.game?.isOver == false { cabinet.show(.menu) }
        }
    }

    /// The round on a `TimelineView`'s clock, where there is no display link
    /// to ask. Its dates are not the display's frames: see ``ArcadeFrameClock``.
    private var timeline: some View {
        // 60 Hz is the arcade's own rate; ProMotion's 120 doubles the work
        // and the round looks no different.
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            frame(at: timeline.date.timeIntervalSinceReferenceDate)
        }
    }

    /// `-piruArcadeTimeline` plays a DEBUG build's round on the `TimelineView`
    /// clock on a phone too, to set the two clocks side by side.
    private static let usesTimeline: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-piruArcadeTimeline")
        #else
            false
        #endif
    }()

    private func step(to date: Double) -> Double {
        #if DEBUG
            ArcadePacing.shared?.note(date: date)
        #endif
        return cabinet.step(to: date)
    }

    /// The round stepped to `date`, and drawn.
    @ViewBuilder
    private func frame(at date: Double) -> some View {
        let clock = step(to: date)
        // The round is read after the step: a new run swaps it.
        if let game = cabinet.game {
            let scene = game.scene
            let dark = colorScheme == .dark
            let held = cabinet.card != nil || !cabinet.offer.isEmpty || cabinet.victory
            ZStack {
                skins.current.background.opacity(0.82)
                    .ignoresSafeArea()
                // The frame goes in as a value: a canvas that captured only the
                // round, one reference that never changes, would look unchanged
                // to SwiftUI and keep its last frame.
                Canvas { context, _ in scene.draw(in: &context, dark: dark) }
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .gesture(steering(game))
                #if canImport(UIKit)
                    // Another finger while one steers: a tap rolls, held it is focus.
                    .gesture(ArcadeSecondFinger(tap: { game.roll() }, hold: { game.focused = $0 }))
                #endif
                    .accessibilityHidden(true)
                // Under a card the round is only a picture: its HUD steps aside.
                if !held {
                    floats(game, clock: clock)
                    hud(game, clock: clock)
                    if let spell = game.spellShow {
                        spellBanner(spell, arcade: game.arcade, clock: clock)
                    }
                }
                if let tutorial = cabinet.tutorial, !held {
                    ArcadeTutorialBanner(tutorial: tutorial, arcade: game.arcade, font: hudFont) { cabinet.newRun() }
                }
                if !game.isOver, !held {
                    bombButton(game)
                }
                if held {
                    ArcadeCards(cabinet: cabinet, game: game)
                }
            }
        }
    }

    /// The ship moves by the finger's travel from where it went down, so it
    /// never hides under the finger. Focused, the same travel moves it half
    /// as far; a change of focus mid-drag starts the travel over from there,
    /// so the ship does not jump.
    private func steering(_ game: ArcadeGame) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let base = cabinet.profile.drag.gain
                let gain = game.focused ? base / 2 : base
                if grab == nil {
                    let now = Date.now.timeIntervalSinceReferenceDate
                    if now - lastDown < 0.3 { game.roll() }
                    lastDown = now
                }
                if grab == nil || grab?.gain != gain || grab?.field != game.size {
                    grab = (value.location, game.target, gain, game.size)
                }
                if let grab {
                    game.target = CGPoint(x: grab.target.x + (value.location.x - grab.touch.x) * gain, y: grab.target.y + (value.location.y - grab.touch.y) * gain)
                }
            }
            .onEnded { _ in grab = nil }
    }

    /// The card in play, under the boss's health bar: its time on the left; on
    /// the right, stars for the spells still to come and, for a spell, its
    /// name, sliding in as it is declared.
    private func spellBanner(_ spell: SpellShow, arcade: SkinArcade, clock: Double) -> some View {
        VStack {
            HStack(alignment: .top) {
                Text(verbatim: String(format: "%02d", Int(spell.timeLeft.rounded(.up))))
                    .foregroundStyle(spell.timeLeft < 10 ? arcade.raider : arcade.star)
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    if spell.spellsAfter > 0 {
                        Text(verbatim: String(repeating: "★", count: spell.spellsAfter)).foregroundStyle(arcade.pow)
                    }
                    if let name = spell.name {
                        let u = min(1, (clock - spell.startedAt) / 0.4)
                        Text(name)
                            .foregroundStyle(arcade.star)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(arcade.raider.opacity(0.35), in: .rect(cornerRadius: 3))
                            .offset(x: (1 - u) * 260)
                            .opacity(u)
                    }
                }
            }
            .font(hudFont)
            .padding(.horizontal, 20)
            .padding(.top, 116)
            Spacer()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The thumb's button, bottom right: the bomb, with how many you hold.
    /// It turns red in the moment a bomb would still cancel a hit.
    private func bombButton(_ game: ArcadeGame) -> some View {
        let arcade = game.arcade
        let color = game.pendingHitAt != nil ? arcade.raider : arcade.border
        return VStack {
            Spacer()
            HStack {
                Spacer()
                Button { game.useBomb() } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(color)
                        .frame(width: 60, height: 60)
                        .background(skins.current.background.opacity(0.7), in: Circle())
                        .overlay(Circle().stroke(color, lineWidth: 2))
                        .overlay(alignment: .topTrailing) {
                            Text(verbatim: "\(game.bombsHeld)")
                                .font(hudFont)
                                .foregroundStyle(arcade.star)
                                .padding(5)
                                .background(arcade.border, in: Circle())
                        }
                }
                .opacity(game.bombsHeld > 0 ? 1 : 0.35)
                .accessibilityLabel(Text("Bomb"))
                .accessibilityValue(Text(verbatim: "\(game.bombsHeld)"))
            }
            .padding(.trailing, 20)
            .padding(.bottom, 84)
        }
    }

    /// Points where they were earned, rising and fading: Hebi's floating text.
    /// Laid over the canvas in its own coordinates, safe area and all.
    private func floats(_ game: ArcadeGame, clock: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(game.floats.enumerated()), id: \.offset) { _, float in
                let u = (clock - float.at) / ArcadeFloat.life
                Text(verbatim: float.text)
                    .font(hudFont)
                    .foregroundStyle(float.color)
                    .shadow(color: .black.opacity(0.8), radius: 0, x: 1, y: 1)
                    .opacity(u < 0.6 ? 1 : max(0, (1 - u) / 0.4))
                    .fixedSize()
                    .position(x: float.p.x, y: float.p.y - 26 * u)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hud(_ game: ArcadeGame, clock: Double) -> some View {
        let arcade = game.arcade
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Button { cabinet.leave() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(arcade.star)
                        .frame(width: 36, height: 36)
                        .background(arcade.star.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(Text("Leave the game"))
                // Hebi's pause: the round holds exactly where it is, under
                // the cabinet's menu.
                Button { cabinet.show(.menu) } label: {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(arcade.star)
                        .frame(width: 36, height: 36)
                        .background(arcade.star.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(Text("Pause the game"))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Score").textCase(.uppercase).foregroundStyle(arcade.border)
                    Text(verbatim: String(format: "%06d", game.score)).foregroundStyle(arcade.star)
                }
                // A trainer run, the tutorial and the daily set no best.
                if !cabinet.training, !cabinet.daily {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Best").textCase(.uppercase).foregroundStyle(arcade.border)
                        Text(verbatim: String(format: "%06d", max(cabinet.best, game.score))).foregroundStyle(arcade.star)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(cabinet.tutorial != nil ? "Lesson" : cabinet.training ? "Trainer" : cabinet.daily ? "Daily" : "Wave")
                        .textCase(.uppercase).foregroundStyle(arcade.border)
                        .lineLimit(1).fixedSize()
                    Text(verbatim: "\(cabinet.tutorial.map { min($0.progress.0, $0.progress.1) } ?? game.wave)").foregroundStyle(arcade.star)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(verbatim: game.tuning.invincible ? "∞" : String(repeating: "▲", count: max(0, game.lives))).foregroundStyle(arcade.star)
                    Text(verbatim: game.tuning.endlessRolls ? "◎∞" : String(repeating: "◎", count: game.loops)).foregroundStyle(arcade.pow)
                    if game.bombsHeld > 0 {
                        Text(verbatim: String(repeating: "✦", count: game.bombsHeld)).foregroundStyle(arcade.border)
                    }
                    if game.plating > 0 {
                        Text(verbatim: String(repeating: "◆", count: game.plating)).foregroundStyle(arcade.snake)
                    }
                }
                .accessibilityHidden(true)
            }
            .font(hudFont)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            // The readouts, under the score: the snake's risk multiplier (red
            // while it is still climbing), Hebi's combo while one is running,
            // the grazes, and a time attack's clock, red in its last ten
            // seconds. A boss's health bar and its card's banner take that
            // line, so they sit below both while one is up.
            HStack(spacing: 14) {
                if game.multiplier > 1.05 {
                    Text(verbatim: String(format: "×%.1f", game.multiplier)).foregroundStyle(game.hunting ? arcade.raider : arcade.snake)
                }
                if game.comboMultiplier > 1 {
                    Text(verbatim: "×\(game.comboMultiplier.formatted(.number.precision(.fractionLength(0 ... 1)))) · \(game.comboCount)")
                        .foregroundStyle(arcade.pow)
                }
                if game.grazes > 0 {
                    Text("Graze \(game.grazes)").foregroundStyle(arcade.snake)
                }
                if let left = game.timeLeft {
                    Text(verbatim: String(format: "%d:%02d", Int(left) / 60, Int(left) % 60))
                        .foregroundStyle(left < 10 ? arcade.raider : arcade.star)
                }
                #if DEBUG
                    if let pacing = ArcadePacing.shared {
                        Text(verbatim: pacing.line).foregroundStyle(arcade.star)
                    }
                #endif
                Spacer(minLength: 0)
            }
            .font(hudFont)
            .padding(.leading, game.bossOut ? 20 : 116)
            .padding(.top, game.bossOut ? 126 : 8)
            .accessibilityHidden(true)
            Spacer()
            // A pickup's word: pops in large, settles, fades.
            if let callout = game.callout, clock - callout.at < 1.3, !game.isOver {
                let u = (clock - callout.at) / 1.3
                Text(callout.text)
                    .textCase(.uppercase)
                    .font(hudFont)
                    .foregroundStyle(arcade.pow)
                    .scaleEffect(1.9 - 0.5 * min(1, u * 4))
                    .opacity(u < 0.75 ? 1 : (1 - u) * 4)
                    .accessibilityHidden(true)
                Spacer()
            }
            if game.isOver, cabinet.card == nil {
                Text("Game over")
                    .textCase(.uppercase)
                    .font(hudFont)
                    .foregroundStyle(arcade.raider)
                    .scaleEffect(1.8)
                Spacer()
            } else if clock - game.startedAt < 3.5, cabinet.tutorial == nil, cabinet.card == nil {
                let since = clock - game.startedAt
                VStack(spacing: 8) {
                    Text("Drag to fly, double-tap to roll")
                    #if canImport(UIKit)
                        Text("Hold another finger to focus")
                    #endif
                }
                .font(hudFont)
                .foregroundStyle(arcade.star.opacity(since < 2.5 ? 0.9 : (3.5 - since) * 0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
        }
    }
}

/// The arcade's lettering: the skin's label face, or a monospaced system one.
enum ArcadeType {
    static func label(size: CGFloat) -> Font {
        #if canImport(UIKit)
            SkinFace.label(weight: .regular, size: size, relativeTo: .caption) ?? .system(size: size + 1, weight: .bold, design: .monospaced)
        #else
            .system(size: size + 1, weight: .bold, design: .monospaced)
        #endif
    }
}

// MARK: - Pacing

#if DEBUG
    /// `-piruArcadePacing` counts how evenly a round's frames come and shows
    /// it under the score: frames drawn, how many came more than 4 ms off a
    /// sixtieth of a second after the one before, and the longest wait. The
    /// round's end prints the same line.
    @MainActor
    final class ArcadePacing {
        static let shared: ArcadePacing? = ProcessInfo.processInfo.arguments.contains("-piruArcadePacing") ? ArcadePacing() : nil

        private var frames = 0, uneven = 0, worst = 0.0
        private var lastDate = 0.0, lastAt = 0.0

        func note(date: Double) {
            // A second pass over the same frame is not a frame.
            guard date != lastDate else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if lastAt > 0 {
                let wait = (now - lastAt) * 1_000
                frames += 1
                if abs(wait - 1_000.0 / 60) > 4 { uneven += 1 }
                worst = max(worst, wait)
            }
            lastDate = date
            lastAt = now
        }

        func reset() {
            (frames, uneven, worst, lastAt) = (0, 0, 0, 0)
        }

        var line: String {
            String(format: "%d frames, %d uneven, worst %.0f ms", frames, uneven, worst)
        }
    }
#endif
