import SwiftUI

// The cabinet's cards: what is laid over a held round. The pause menu and
// what it opens (the hangar, the trainer), the boost between waves, the
// victory card and the card a run ends on. Kurage Rush's screens, kept inside
// the cabinet: nothing here exists until a round has been taken.

// MARK: - Pieces

/// A button in the arcade's lettering: a word in a bordered plate.
private struct ArcadeButton: View {
    let title: LocalizedStringResource
    var color: Color
    var size: CGFloat = 11
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .textCase(.uppercase)
                .font(ArcadeType.label(size: size))
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(minWidth: 96)
                .background(.black.opacity(0.55), in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(color, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

/// A capsule as the round draws it, for a list.
private struct ArcadeCapsuleIcon: View {
    let power: ArcadePower
    let arcade: SkinArcade

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: size.width / 2 - 11, y: size.height / 2 - 8, width: 22, height: 16)
            let shell = Path(roundedRect: rect, cornerRadius: 4)
            context.stroke(shell, with: .color(ArcadeDraw.outline), lineWidth: 2)
            context.fill(shell, with: .color(power.shell(arcade).opacity(0.9)))
            if let mark = ArcadeSprite.pows[power] {
                context.fill(mark.applying(CGAffineTransform(translationX: size.width / 2, y: size.height / 2)), with: .color(.black.opacity(0.8)))
            }
        }
        .frame(width: 28, height: 22)
        .accessibilityHidden(true)
    }
}

/// The dimmed ground every card sits on, and its column.
private struct ArcadeCard<Content: View>: View {
    var scrolls = false
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            if scrolls {
                ScrollView {
                    column.padding(.vertical, 28)
                }
            } else {
                column
            }
        }
    }

    private var column: some View {
        VStack(spacing: 16) { content }
            .padding(.horizontal, 24)
            .frame(maxWidth: 380)
    }
}

// MARK: - Cards

/// Whichever card the cabinet is showing. A boost waiting to be picked and
/// the victory card come before the menu: the round is held for them.
struct ArcadeCards: View {
    let cabinet: ArcadeCabinet
    let game: ArcadeGame

    var body: some View {
        let arcade = game.arcade
        Group {
            switch cabinet.card {
            case .hangar: ArcadeHangarCard(cabinet: cabinet, profile: cabinet.profile, arcade: arcade)
            case .trainer: ArcadeTrainerCard(cabinet: cabinet, arcade: arcade)
            case .over: ArcadeOverCard(cabinet: cabinet, arcade: arcade)
            case .menu: ArcadeMenuCard(cabinet: cabinet, profile: cabinet.profile, arcade: arcade)
            case nil:
                if cabinet.victory {
                    ArcadeVictoryCard(cabinet: cabinet, game: game)
                } else {
                    ArcadeBoostCard(cabinet: cabinet, arcade: arcade)
                }
            }
        }
        .transition(.opacity)
    }
}

/// The pause menu: back to the round, or to anything else the cabinet does.
private struct ArcadeMenuCard: View {
    let cabinet: ArcadeCabinet
    @Bindable var profile: ArcadeProfile
    let arcade: SkinArcade

    var body: some View {
        ArcadeCard(scrolls: true) {
            Text("Paused")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 18))
                .foregroundStyle(arcade.snake)
            ArcadeButton(title: "Resume", color: arcade.snake, size: 13) { cabinet.back() }
            difficulty
            HStack(spacing: 12) {
                ArcadeButton(title: "New run", color: arcade.pow) { cabinet.newRun() }
                ArcadeButton(title: "Daily run", color: arcade.invader) { cabinet.playDaily() }
            }
            let daily = profile.dailyBest(ArcadeCabinet.today)
            if daily > 0 {
                Text("Today's best \(String(format: "%06d", daily))")
                    .font(ArcadeType.label(size: 8))
                    .foregroundStyle(arcade.invader)
            }
            HStack(spacing: 12) {
                ArcadeButton(title: "Hangar", color: arcade.border) { cabinet.show(.hangar) }
                ArcadeButton(title: "Trainer", color: arcade.border) { cabinet.show(.trainer) }
            }
            ArcadeButton(title: "How to play", color: arcade.star, size: 9) { cabinet.learn() }
            settings
            ArcadeButton(title: "Leave the game", color: arcade.raider, size: 9) { cabinet.leave() }
        }
    }

    /// The difficulty for the next run, with what it means and how it has gone.
    private var difficulty: some View {
        let all = ArcadeDifficulty.allCases
        let index = all.firstIndex(of: profile.difficulty) ?? 1
        return VStack(spacing: 8) {
            HStack(spacing: 14) {
                arrow("chevron.left", label: "Easier") { profile.difficulty = all[(index + all.count - 1) % all.count] }
                Text(profile.difficulty.name)
                    .textCase(.uppercase)
                    .font(ArcadeType.label(size: 13))
                    .foregroundStyle(arcade.pow)
                    .frame(minWidth: 120)
                arrow("chevron.right", label: "Harder") { profile.difficulty = all[(index + 1) % all.count] }
            }
            Text(profile.difficulty.blurb)
                .font(ArcadeType.label(size: 8))
                .foregroundStyle(arcade.star.opacity(0.75))
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Text("Best \(String(format: "%06d", profile.best(profile.difficulty)))")
                if profile.clears(profile.difficulty) > 0 {
                    Text("Cleared")
                    Image(systemName: "checkmark")
                }
            }
            .font(ArcadeType.label(size: 8))
            .foregroundStyle(arcade.border)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func arrow(_ symbol: String, label: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(arcade.pow)
                .frame(width: 40, height: 40)
                .background(arcade.pow.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// How far the ship moves for a finger's travel, and the bullet assist.
    private var settings: some View {
        VStack(spacing: 10) {
            row("Drag speed") {
                ForEach(ArcadeDragSpeed.allCases) { speed in
                    chip(Text(speed.name), on: profile.drag == speed) { profile.drag = speed }
                }
            }
            row("Enemy bullets") {
                ForEach(ArcadeBulletAssist.allCases) { assist in
                    chip(Text(verbatim: assist.name), on: profile.bullets == assist) { profile.bullets = assist }
                }
            }
            Text("Slower bullets start with the next run. A run with them sets no best.")
                .font(ArcadeType.label(size: 7))
                .foregroundStyle(arcade.star.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .padding(.top, 6)
    }

    private func row(_ title: LocalizedStringResource, @ViewBuilder chips: () -> some View) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 8))
                .foregroundStyle(arcade.border)
            HStack(spacing: 8) { chips() }
        }
    }

    private func chip(_ label: Text, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(ArcadeType.label(size: 9))
                .foregroundStyle(on ? .black : arcade.star)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(on ? arcade.star : arcade.star.opacity(0.12), in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The hangar: what coins buy, kept from run to run.
private struct ArcadeHangarCard: View {
    let cabinet: ArcadeCabinet
    let profile: ArcadeProfile
    let arcade: SkinArcade

    var body: some View {
        ArcadeCard(scrolls: true) {
            Text("Hangar")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 18))
                .foregroundStyle(arcade.snake)
            Text(verbatim: "◈ \(profile.coins)")
                .font(ArcadeType.label(size: 12))
                .foregroundStyle(arcade.pow)
                .accessibilityLabel(Text("\(profile.coins) coins"))
            Text("Coins come from every run. What they buy starts with your next one.")
                .font(ArcadeType.label(size: 7))
                .foregroundStyle(arcade.star.opacity(0.6))
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                ForEach(ArcadeUpgrade.allCases) { upgrade in
                    row(upgrade)
                }
            }
            ArcadeButton(title: "Back", color: arcade.snake) { cabinet.back() }
        }
    }

    private func row(_ upgrade: ArcadeUpgrade) -> some View {
        let level = profile.level(upgrade), price = profile.price(upgrade)
        let affordable = price.map { profile.coins >= $0 } ?? false
        return HStack(spacing: 10) {
            ArcadeCapsuleIcon(power: upgrade.sprite, arcade: arcade)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(upgrade.name)
                        .textCase(.uppercase)
                        .font(ArcadeType.label(size: 9))
                        .foregroundStyle(arcade.star)
                    Text(verbatim: String(repeating: "■", count: level) + String(repeating: "□", count: upgrade.costs.count - level))
                        .font(.system(size: 9))
                        .foregroundStyle(arcade.snake)
                        .accessibilityLabel(Text("Level \(level) of \(upgrade.costs.count)"))
                }
                Text(upgrade.blurb)
                    .font(ArcadeType.label(size: 7))
                    .foregroundStyle(arcade.star.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let price {
                Button { profile.buy(upgrade) } label: {
                    Text(verbatim: "◈ \(price)")
                        .font(ArcadeType.label(size: 9))
                        .foregroundStyle(affordable ? .black : arcade.star.opacity(0.4))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(affordable ? arcade.pow : arcade.star.opacity(0.1), in: .rect(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(!affordable)
                .accessibilityLabel(Text("Buy for \(price) coins"))
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(arcade.invader)
                    .accessibilityLabel(Text("Bought"))
            }
        }
        .padding(10)
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }
}

/// The trainer: any wave, with any help, for nothing.
private struct ArcadeTrainerCard: View {
    @Bindable var cabinet: ArcadeCabinet
    let arcade: SkinArcade

    var body: some View {
        ArcadeCard {
            Text("Trainer")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 18))
                .foregroundStyle(arcade.border)
            Text("Practice anything. No coins, no best.")
                .font(ArcadeType.label(size: 8))
                .foregroundStyle(arcade.star.opacity(0.7))
            HStack(spacing: 14) {
                step("minus", label: "Earlier wave") { cabinet.trainer.wave = max(1, cabinet.trainer.wave - 1) }
                VStack(spacing: 4) {
                    Text("Wave \(cabinet.trainer.wave)")
                        .textCase(.uppercase)
                        .font(ArcadeType.label(size: 13))
                        .foregroundStyle(arcade.pow)
                    if let boss = ArcadeBossKind.on(wave: cabinet.trainer.wave, schedule: .rush) {
                        Text(boss.name)
                            .font(ArcadeType.label(size: 8))
                            .foregroundStyle(arcade.raider)
                    }
                }
                .frame(minWidth: 130)
                step("plus", label: "Later wave") { cabinet.trainer.wave = min(48, cabinet.trainer.wave + 1) }
            }
            Text("Every sixth wave is a boss: Bitjelly on 6, the Abductor on 12, Ryūjin on 18, and Orochi on 24.")
                .font(ArcadeType.label(size: 7))
                .foregroundStyle(arcade.star.opacity(0.6))
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                Toggle(isOn: $cabinet.trainer.invincible) { Text("Invincible") }
                Toggle(isOn: $cabinet.trainer.endlessRolls) { Text("Endless rolls") }
                Toggle(isOn: $cabinet.trainer.fullPower) { Text("Full power") }
            }
            .font(ArcadeType.label(size: 10))
            .foregroundStyle(arcade.star)
            .tint(arcade.border)
            Text("Full power: five-way, wingmen, missiles, orbitals and three shields. Bosses arrive furious.")
                .font(ArcadeType.label(size: 7))
                .foregroundStyle(arcade.star.opacity(0.6))
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                ArcadeButton(title: "Back", color: arcade.snake) { cabinet.back() }
                ArcadeButton(title: "Start", color: arcade.pow) { cabinet.train() }
            }
        }
    }

    private func step(_ symbol: String, label: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(arcade.pow)
                .frame(width: 40, height: 40)
                .background(arcade.pow.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// Three boosts, one to keep for the run.
private struct ArcadeBoostCard: View {
    let cabinet: ArcadeCabinet
    let arcade: SkinArcade

    var body: some View {
        ArcadeCard {
            Text("Pick a boost")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 16))
                .foregroundStyle(arcade.pow)
            ForEach(cabinet.offer) { boost in
                Button { cabinet.pick(boost) } label: {
                    HStack(spacing: 12) {
                        ArcadeCapsuleIcon(power: boost.sprite, arcade: arcade)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(boost.name)
                                .textCase(.uppercase)
                                .font(ArcadeType.label(size: 11))
                                .foregroundStyle(arcade.star)
                            Text(boost.blurb)
                                .font(ArcadeType.label(size: 7))
                                .foregroundStyle(arcade.star.opacity(0.7))
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(.black.opacity(0.6), in: .rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(arcade.snake, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The last boss fell: the run's numbers, and on into the second loop or out.
private struct ArcadeVictoryCard: View {
    let cabinet: ArcadeCabinet
    let game: ArcadeGame

    var body: some View {
        let arcade = game.arcade
        ArcadeCard {
            Text("Rush cleared!")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 18))
                .foregroundStyle(arcade.pow)
            Text("Bitjelly, the Abductor, Ryūjin and Orochi all fell.")
                .font(ArcadeType.label(size: 8))
                .foregroundStyle(arcade.star.opacity(0.8))
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                stat("Score", String(format: "%06d", game.score), arcade)
                stat("Spells captured", "\(game.spellsCaptured)", arcade)
                stat("Grazes", "\(game.grazes)", arcade)
                stat("Best multiplier", "×\(game.peakMultiplier.formatted(.number.precision(.fractionLength(1))))", arcade)
            }
            HStack(spacing: 12) {
                ArcadeButton(title: "Finish", color: arcade.snake) { cabinet.finishCleared() }
                ArcadeButton(title: "Loop 2", color: arcade.raider) { cabinet.continueLoop() }
            }
        }
    }

    private func stat(_ label: LocalizedStringResource, _ value: String, _ arcade: SkinArcade) -> some View {
        HStack {
            Text(label).textCase(.uppercase).foregroundStyle(arcade.border)
            Spacer()
            Text(verbatim: value).foregroundStyle(arcade.star)
        }
        .font(ArcadeType.label(size: 10))
        .frame(maxWidth: 260)
    }
}

/// The card a run ends on: what it scored, what it paid, what ended it.
private struct ArcadeOverCard: View {
    let cabinet: ArcadeCabinet
    let arcade: SkinArcade

    var body: some View {
        let outcome = cabinet.outcome
        ArcadeCard {
            Text(outcome.cleared ? "Rush cleared" : "Game over")
                .textCase(.uppercase)
                .font(ArcadeType.label(size: 18))
                .foregroundStyle(outcome.cleared ? arcade.pow : arcade.raider)
            if let cause = outcome.cause {
                VStack(spacing: 5) {
                    Text("Downed by").textCase(.uppercase).foregroundStyle(arcade.border)
                    Text(cause).foregroundStyle(arcade.star)
                }
                .font(ArcadeType.label(size: 8))
                .multilineTextAlignment(.center)
            }
            Text(verbatim: String(format: "%06d", outcome.score))
                .font(ArcadeType.label(size: 20))
                .foregroundStyle(arcade.star)
                .accessibilityLabel(Text("Score \(outcome.score)"))
            if outcome.wasBest {
                Text("New best!")
                    .textCase(.uppercase)
                    .font(ArcadeType.label(size: 10))
                    .foregroundStyle(arcade.pow)
            }
            if outcome.training {
                Text("Trainer run")
                    .textCase(.uppercase)
                    .font(ArcadeType.label(size: 9))
                    .foregroundStyle(arcade.border)
            } else {
                Text(verbatim: "+◈ \(outcome.coins)")
                    .font(ArcadeType.label(size: 12))
                    .foregroundStyle(arcade.pow)
                    .accessibilityLabel(Text("\(outcome.coins) coins"))
            }
            if let share = outcome.share {
                ShareLink(item: share) {
                    Text("Share today's run")
                        .textCase(.uppercase)
                        .font(ArcadeType.label(size: 9))
                        .foregroundStyle(arcade.invader)
                }
            }
            ArcadeButton(title: "Play again", color: arcade.pow, size: 13) {
                if outcome.training { cabinet.train() } else { cabinet.newRun() }
            }
            HStack(spacing: 12) {
                ArcadeButton(title: "Hangar", color: arcade.border) { cabinet.show(.hangar) }
                ArcadeButton(title: "Leave the game", color: arcade.snake, size: 9) { cabinet.leave() }
            }
        }
    }
}

/// The lesson in hand, with a way out. It sits at the bottom, below the
/// fight. Only Skip takes a touch: steering passes straight through it.
struct ArcadeTutorialBanner: View {
    let tutorial: ArcadeTutorial
    let arcade: SkinArcade
    let font: Font
    let skip: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(alignment: .center, spacing: 10) {
                if tutorial.passing {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(arcade.invader)
                        .accessibilityHidden(true)
                }
                Text(tutorial.lesson.prompt)
                    .font(font)
                    .foregroundStyle(arcade.star)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(false)
                Spacer(minLength: 0)
                Button(action: skip) {
                    Text("Skip")
                        .textCase(.uppercase)
                        .font(font)
                        .foregroundStyle(arcade.border)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(.black.opacity(0.7), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(tutorial.passing ? arcade.invader : arcade.snake, lineWidth: 1.5).allowsHitTesting(false))
            .padding(.horizontal, 16)
            .padding(.bottom, 150)
        }
    }
}

extension ArcadeBossKind {
    var name: LocalizedStringResource {
        switch self {
        case .bitjelly: "Bitjelly"
        case .abductor: "The Abductor"
        case .ryujin: "Ryūjin"
        case .orochi: "Orochi"
        }
    }
}
