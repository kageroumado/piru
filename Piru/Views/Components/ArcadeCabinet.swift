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
@Observable @MainActor
final class ArcadeCabinet {
    static let shared = ArcadeCabinet(defaults: .standard)

    private(set) var isPlaying = false
    private(set) var best: Int
    /// The round in play; set and cleared with `isPlaying`.
    @ObservationIgnored private(set) var game: ArcadeGame?
    /// The round the backdrop plays, made on first sight of the arcade skin.
    @ObservationIgnored private var idle: ArcadeGame?
    /// The window the backdrops fill, measured at the root.
    @ObservationIgnored var windowSize: CGSize = .zero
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
        round.takeOver(tuning: .rush)
        game = round
        idle = nil
        isPlaying = true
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
            if !autoPlayed, ProcessInfo.processInfo.arguments.contains("-piruArcadePlay") {
                autoPlayed = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard !isPlaying, let round = self.idle else { return }
                    round.takeOver(tuning: .rush)
                    game = round
                    self.idle = nil
                    isPlaying = true
                }
            }
        #endif
        return idle.scene
    }

    func end() {
        if let game, game.score > best {
            best = game.score
            defaults.set(best, forKey: Self.bestKey)
        }
        game = nil
        isPlaying = false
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
                if cabinet.isPlaying, let game = cabinet.game {
                    ArcadePlayView(game: game, best: cabinet.best) { cabinet.end() }
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: cabinet.isPlaying)
    }
}

// MARK: - Play view

private struct ArcadePlayView: View {
    let game: ArcadeGame
    let best: Int
    let leave: () -> Void

    @State private var skins = SkinStore.shared
    /// Where the finger went down and where the ship was aiming then: the ship
    /// moves by the finger's travel, so it never hides under the finger.
    @State private var grab: (touch: CGPoint, target: CGPoint, gain: CGFloat)?
    @State private var lastDown = 0.0
    /// Resolved once: the face lookup goes through UIKit and the HUD is
    /// rebuilt every frame.
    @State private var hudFont = ArcadePlayView.makeHUDFont()
    #if canImport(UIKit)
        /// The display's frames, at 60 a second: see ``ArcadeFrameClock``.
        @State private var frames = ArcadeFrameClock()
    #endif
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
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
        return game.advance(to: date)
    }

    /// The round stepped to `date`, and drawn.
    @ViewBuilder
    private func frame(at date: Double) -> some View {
        let clock = step(to: date)
        let scene = game.scene
        let dark = colorScheme == .dark
        ZStack {
            skins.current.background.opacity(0.82)
                .ignoresSafeArea()
            // The frame goes in as a value: a canvas that captured only the
            // round, one reference that never changes, would look unchanged
            // to SwiftUI and keep its last frame.
            Canvas { context, _ in scene.draw(in: &context, dark: dark) }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(steering)
            #if canImport(UIKit)
                // Another finger while one steers: a tap rolls, held it is focus.
                .gesture(ArcadeSecondFinger(tap: { game.roll() }, hold: { game.focused = $0 }))
            #endif
                .accessibilityHidden(true)
            floats(clock: clock)
            hud(clock: clock)
            if let spell = game.spellShow {
                spellBanner(spell, clock: clock)
            }
            if !game.isOver, !game.isPaused {
                bombButton
            }
            if game.finished {
                Color.clear.task { leave() }
            }
        }
    }

    /// The ship moves by the finger's travel from where it went down, so it
    /// never hides under the finger. Focused, the same travel moves it half
    /// as far; a change of focus mid-drag starts the travel over from there,
    /// so the ship does not jump.
    private var steering: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let gain: CGFloat = game.focused ? 0.6 : 1.2
                if grab == nil {
                    let now = Date.now.timeIntervalSinceReferenceDate
                    if now - lastDown < 0.3 { game.roll() }
                    lastDown = now
                }
                if grab == nil || grab?.gain != gain {
                    grab = (value.location, game.target, gain)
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
    private func spellBanner(_ spell: SpellShow, clock: Double) -> some View {
        let arcade = game.arcade
        return VStack {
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
    private var bombButton: some View {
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
    private func floats(clock: Double) -> some View {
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

    private func hud(clock: Double) -> some View {
        let arcade = game.arcade
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Button(action: leave) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(arcade.star)
                        .frame(width: 36, height: 36)
                        .background(arcade.star.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(Text("Leave the game"))
                // Hebi's pause: the round holds exactly where it is.
                Button { game.isPaused.toggle() } label: {
                    Image(systemName: game.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(arcade.star)
                        .frame(width: 36, height: 36)
                        .background(arcade.star.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(game.isPaused ? Text("Resume the game") : Text("Pause the game"))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Score").textCase(.uppercase).foregroundStyle(arcade.border)
                    Text(verbatim: String(format: "%06d", game.score)).foregroundStyle(arcade.star)
                    // The snake's risk multiplier, red while it is still climbing.
                    if game.multiplier > 1.05 {
                        Text(verbatim: String(format: "×%.1f", game.multiplier)).foregroundStyle(game.hunting ? arcade.raider : arcade.snake)
                    }
                    if game.grazes > 0 {
                        Text("Graze \(game.grazes)").foregroundStyle(arcade.snake)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Best").textCase(.uppercase).foregroundStyle(arcade.border)
                    Text(verbatim: String(format: "%06d", max(best, game.score))).foregroundStyle(arcade.star)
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
            // Hebi's two readouts, under the score: the combo while one is
            // running, and a time attack's clock, red in its last ten seconds.
            HStack(spacing: 14) {
                if game.comboMultiplier > 1 {
                    Text(verbatim: "×\(game.comboMultiplier.formatted(.number.precision(.fractionLength(0 ... 1)))) · \(game.comboCount)")
                        .foregroundStyle(arcade.pow)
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
            .padding(.leading, 116)
            .padding(.top, 8)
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
            if game.isPaused, !game.isOver {
                Text("Paused")
                    .textCase(.uppercase)
                    .font(hudFont)
                    .foregroundStyle(arcade.star)
                    .scaleEffect(1.8)
                Spacer()
            } else if game.isOver {
                Text("Game over")
                    .textCase(.uppercase)
                    .font(hudFont)
                    .foregroundStyle(arcade.raider)
                    .scaleEffect(1.8)
                Spacer()
            } else if clock - game.startedAt < 3.5 {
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

    private static func makeHUDFont() -> Font {
        #if canImport(UIKit)
            SkinFace.label(weight: .regular, size: 10, relativeTo: .caption) ?? .system(size: 11, weight: .bold, design: .monospaced)
        #else
            .system(size: 11, weight: .bold, design: .monospaced)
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
