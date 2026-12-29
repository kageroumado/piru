import SwiftUI

/// A skin's decoration set: the scene `SkinBackdrop` draws behind every
/// screen, the glyph stickers it scatters over it, the pair that sits on a
/// glance card's corners, and the one that floats up from a tap.
struct SkinDecorations: Sendable {
    let scene: SkinScene
    /// Stickers scattered over the scene. Empty for none.
    let glyphs: [SkinGlyph]
    /// (top-right, bottom-left) on the large cards. `nil` for none.
    let frameCorners: (SkinGlyph, SkinGlyph)?
    /// Spawned at every tap by `TapTrail`. `nil` for none.
    let tapGlyph: SkinGlyph?
}

/// What `SkinBackdrop` paints under the stickers.
enum SkinScene: Sendable {
    /// ely.pink: a warm glow at the top and a faint dotted ground; the
    /// stickers carry the scene.
    case stickers

    var isArcade: Bool {
        if case .arcade = self { true } else { false }
    }
    /// A night sky: a twinkling, haloed starfield over nebula glows.
    case nightSky(SkinNightSky)
    /// Deep water: a depth gradient, light rays, rising bubbles, and
    /// jellyfish swimming up.
    case underwater(SkinUnderwater)
    /// Washi paper, raked sand around stones, sakura petals.
    case paper(SkinPaperGarden)
    /// A northern lake: peaks, spruce, an aurora and its reflection,
    /// fireflies on the bank. By day, nacreous cloud.
    case fireflies(SkinFireflies)
    /// Falling snow and frost at the corners.
    case snow(SkinSnow)
    /// A perspective neon grid, pixel stars, a snake.
    case arcade(SkinArcade)
    /// A sky that follows the real time of day and season.
    case sky(SkinSky)
    /// dose.wiki: their page halos and their molecule ring, faint and slow.
    case molecule(SkinMolecule)
    /// Hanabi: a hillside of house lights at night, fireworks going up
    /// from all over it in the game's five suits, and shells from the street
    /// below opening over the ridge.
    case fireworks(SkinFireworks)
    /// Selenia: an engraved chart wheel turning under a faint dome.
    case ephemeris(SkinEphemeris)
    /// Kaleidoscope: light in a folded space, seen through mirrors and
    /// flown through, its colors travelling slowly along the wheel. Drawn by a
    /// shader under the canvas, which carries only the stickers.
    case kaleidoscope
    /// Glyph: flowers drawn out of characters. A bed along the bottom,
    /// wisteria from the top, petals falling, all of it in the wind.
    case glyphGarden(SkinGlyphGarden)
    /// Gatsby: a supercar under a skyline — at night in dark mode, at dusk in
    /// light. Still.
    case nocturne(SkinNocturne)
    /// Irie: a velvet ground, the tricolor as a pinstripe, embossed fan
    /// leaves. Still.
    case velvet(SkinVelvet)

    /// A picture a pushed screen or a sheet covers with stained glass: it
    /// belongs to the tab roots, and copy does not read over it.
    var veilsDepth: Bool {
        if case .nocturne = self { true } else { false }
    }

    /// Frames a second. The sticker scene reads fine at 20 (its motion is a
    /// slow bob of bitmap blits). The Kaleidoscope drifts under a point a
    /// frame at 15, and every frame it draws makes each card over it blur
    /// its backdrop again; under a ring of mirrors the app runs it faster,
    /// see `KaleidoscopeScene.frameRate`. Every other scene runs at 30.
    var frameRate: Double {
        switch self {
        // Wind in a garden is slow: nothing in it moves fast enough to
        // want more.
        case .stickers, .glyphGarden: 20
        case .kaleidoscope: 15
        case .nightSky, .underwater, .paper, .fireflies, .snow, .arcade, .sky, .molecule, .fireworks, .ephemeris, .nocturne, .velvet: 30
        }
    }

    /// The device's tilt moves it. The Kaleidoscope moves by its clock alone:
    /// see `KaleidoscopeMotion`.
    var followsTilt: Bool {
        switch self {
        case .nocturne, .velvet, .kaleidoscope: false
        case .glyphGarden, .stickers, .nightSky, .underwater, .paper, .fireflies, .snow, .arcade, .sky, .molecule, .fireworks, .ephemeris: true
        }
    }

    /// Drawn once and never ticked: the vanity scenes are pictures, not
    /// animations, and cost nothing after the first frame.
    var isStill: Bool {
        switch self {
        case .nocturne, .velvet: true
        case .stickers, .nightSky, .underwater, .paper, .fireflies, .snow, .arcade, .sky, .molecule, .fireworks, .ephemeris, .kaleidoscope, .glyphGarden: false
        }
    }
}

struct SkinNocturne: Sendable {
    /// The dark-mode picture and the light-mode one, resolved in the renderer
    /// like dose.wiki's ring.
    let night: ImageResource
    let dusk: ImageResource
    /// The scrim's color: the skin's background.
    let ground: Color
}

struct SkinVelvet: Sendable {
    /// Red, gold, green: the pinstripe, top band first.
    let stripes: [Color]
    /// The embossed leaves' shadow side and lit side.
    let leafShade: Color
    let leafLight: Color
    /// The two leaves drawn in gold outline.
    let gold: Color
}

/// Selenia's chart wheel: concentric rules, twelve sign sectors and the
/// aspect chords across the middle.
struct SkinEphemeris: Sendable {
    let ink: Color
    let ring: Color
    let star: Color
    /// fire, earth, air, water, in that order, for the sector ticks.
    let elements: [Color]
}

/// Hanabi's night. The five suits are the game's own `Theme.cardColor`
/// values at full saturation — art, not UI roles, so they are never gated.
struct SkinFireworks: Sendable {
    /// Red, yellow, green, blue, white: the game's order.
    let suits: [Color]
    /// The white core every burst opens on.
    let spark: Color
    let star: Color
    /// The valley's lamps: sodium gold by night, amber at first light. Also
    /// a rocket's tail and a willow's strands.
    let lamp: Color
    /// The hills and the roofs, as silhouettes.
    let hill: Color
    /// The powder's smoke lying over the valley.
    let haze: Color
    /// The smoke a shell leaves, and a daytime rocket's thread.
    let smoke: Color
}

/// The Glyph Garden theme's inks (`P` in its `src/flowers.js`), in the
/// order the garden's data names them: reds and pinks for petals, cream and
/// gold for anthers, the lilacs of the iris and the wisteria, three greens
/// for stem, leaf and moss, and the vine's twig.
struct SkinGlyphGarden: Sendable {
    let inks: [Color]
}

struct SkinMolecule: Sendable {
    /// The ring: their mark as a template image, resolved here on the main
    /// actor because the renderer is not.
    let image: ImageResource
    /// The ring is tinted with this.
    let ink: Color
    /// The site's page halos, top / left / right / bottom.
    let halos: [SkinGlow]
}

struct SkinPaperGarden: Sendable {
    let sand1: Color
    let sand2: Color
    let groove: Color
    let stone: Color
    let moss: Color
    let petal: Color
    let firefly: Color
}

struct SkinFireflies: Sendable {
    /// A firefly's core and its glow; the core is also the stars.
    let core: Color
    let glow: Color
    /// Mist on the water.
    let fog: Color
    /// The spruce and the near bank.
    let tree: Color
    /// The range across the lake, and the snow on it.
    let peak: Color
    let snow: Color
    let water: Color
    /// The warm band of a nacreous cloud, and the sun behind the range.
    let pearl: Color
    /// Green, cyan, purple, pink: an aurora from its hem to its crown, and
    /// by day the bands of the mother-of-pearl.
    let aurora: [Color]
}

struct SkinSnow: Sendable {
    /// What falls, and by day the frost and the glitter too.
    let flake: Color
    /// Frost on the glass, the overcast, and the stars when it clears.
    let frost: Color
    /// The far hill and the near one, which is fresh snow.
    let hill: Color
    let drift: Color
    /// The pines and the cabin, in silhouette.
    let pine: Color
    /// The moon by night, the low sun by day.
    let moon: Color
    /// The cabin's lit window.
    let window: Color
}

struct SkinArcade: Sendable {
    /// The skyline's fill, far and near.
    let grid: Color
    let wall: Color
    let border: Color
    let snake: Color
    let snakeBody: Color
    let food: Color
    let star: Color
    /// The invaders' lead row; the others take `wall` and `border`.
    let invader: Color
    /// The red raider formation and every enemy bomb.
    let raider: Color
    /// The power-up capsule a cleared raid drops.
    let pow: Color
}

struct SkinSky: Sendable {
    let night: (Color, Color)
    let day: (Color, Color)
    let sunset: (Color, Color)
    let cloud: Color
    let star: Color
    let rain: Color
    let sun: Color
    let moon: Color
    let auroraPurple: Color
    let auroraCyan: Color
}

/// A radial glow on the ground: color, center, peak opacity.
nonisolated struct SkinGlow: Sendable {
    let color: Color
    let center: UnitPoint
    let opacity: Double

    init(_ color: Color, at center: UnitPoint, opacity: Double) {
        self.color = color
        self.center = center
        self.opacity = opacity
    }
}

struct SkinNightSky: Sendable {
    let starColor: Color
    let haloColor: Color
    /// 1.0 is Astrelia's dense field; Tsuki is sparser.
    let density: Double
    /// The star map's seed — two night skies must never share one.
    var seed: UInt64 = 0x57A2
    /// A sleeping crescent moon.
    let moon: Bool
    /// The moon as drawn art — Tsuki's own icon, lifted with its glow — or
    /// `nil` to draw a crescent by hand.
    var moonImage: ImageResource?
    /// The hand-drawn crescent's closed eyes and smile, and its blush.
    var moonInk: Color = .black
    var moonBlush: Color = .pink
    let glows: [SkinGlow]
}

struct SkinUnderwater: Sendable {
    /// The water column, bottom to top.
    let deep: Color
    let shallow: Color
    /// Light rays from the surface.
    let ray: Color
    let bubble: Color
    /// Bell colors the jellyfish cycle through.
    let bells: [Color]
}

/// One sticker glyph in a token color.
struct SkinGlyph: Sendable {
    let symbol: String
    let color: Color

    init(_ symbol: String, _ color: Color) {
        self.symbol = symbol
        self.color = color
    }
}

extension Skin {
    // MARK: - Decorations

    /// The decoration layer behind every screen. `nil` for skins that keep
    /// the ground plain. Colors come from the skin's own tokens; the app
    /// draws them, so nothing here is content.
    var decorations: SkinDecorations? {
        switch self {
        case .piru, .graphite, .linen, .slate, .substanceWiki:
            nil
        case .elyPink:
            SkinDecorations(
                scene: .stickers,
                glyphs: [
                    SkinGlyph("★", semantic(.caution, .accent)), SkinGlyph("☆", semantic(.caution, .accent)),
                    SkinGlyph("✦", .white), SkinGlyph("✧", .white),
                    SkinGlyph("♡", accentMark), SkinGlyph("♥", accentMark), SkinGlyph("✿", accentMark),
                    SkinGlyph("✚", eyebrow), SkinGlyph("♠", eyebrow), SkinGlyph("✗", eyebrow),
                    SkinGlyph("✦", semantic(.success, .accent)),
                ],
                // The site's `.term::before/::after`: ✧ on the top-right edge, ♡
                // on the bottom-left.
                frameCorners: (SkinGlyph("✧", semantic(.caution, .accent)), SkinGlyph("♡", accentMark)),
                // The site's cursor trail: a ♡ that floats up from every tap.
                tapGlyph: SkinGlyph("♡", accentMark),
            )
        case .tsuki:
            // Tsuki's `DreamyEffects`: a sparse field of haloed stars over two
            // nebula glows, and its sleeping moon.
            SkinDecorations(
                scene: .nightSky(SkinNightSky(
                    starColor: .Skin.Tsuki.Star.core,
                    haloColor: .Skin.Tsuki.Star.halo,
                    density: 0.55,
                    seed: 0x7511,
                    moon: true,
                    moonImage: .Skin.Tsuki.moon,
                    moonInk: palette.titleStroke,
                    moonBlush: semantic(.danger, .accent),
                    glows: [
                        SkinGlow(palette.shadow, at: UnitPoint(x: 0.7, y: 0.3), opacity: 0.22),
                        SkinGlow(semantic(.info, .accent), at: UnitPoint(x: 0.15, y: 0.85), opacity: 0.12),
                    ],
                )),
                glyphs: [
                    SkinGlyph("☾", .Skin.Tsuki.Star.core), SkinGlyph("✦", eyebrow), SkinGlyph("✧", eyebrow),
                    SkinGlyph("⋆", .Skin.Tsuki.Star.core), SkinGlyph("✩", accentMark),
                ],
                frameCorners: (SkinGlyph("☾", .Skin.Tsuki.Star.core), SkinGlyph("✦", eyebrow)),
                tapGlyph: SkinGlyph("✦", .Skin.Tsuki.Star.core),
            )
        case .astrelia:
            // Astrelia's `.starsky`: a dense white/blue field, gold stars.
            SkinDecorations(
                scene: .nightSky(SkinNightSky(
                    starColor: .Skin.Astrelia.Star.core,
                    haloColor: .Skin.Astrelia.Star.halo,
                    density: 1.0,
                    seed: 0xA57A,
                    moon: false,
                    glows: [
                        SkinGlow(accentMark, at: UnitPoint(x: 0.5, y: -0.06), opacity: 0.16),
                        SkinGlow(eyebrow, at: UnitPoint(x: 0.1, y: 1.0), opacity: 0.11),
                        SkinGlow(accentMark, at: UnitPoint(x: 0.95, y: 1.0), opacity: 0.09),
                    ],
                )),
                glyphs: [
                    SkinGlyph("✦", semantic(.caution, .accent)), SkinGlyph("★", semantic(.caution, .accent)),
                    SkinGlyph("✧", .Skin.Astrelia.Star.core), SkinGlyph("⋆", .Skin.Astrelia.Star.core),
                    SkinGlyph("☾", semantic(.caution, .accent)), SkinGlyph("✦", accentMark),
                ],
                frameCorners: (SkinGlyph("✧", semantic(.caution, .accent)), SkinGlyph("⋆", .Skin.Astrelia.Star.core)),
                tapGlyph: SkinGlyph("✦", semantic(.caution, .accent)),
            )
        case .jellyfish:
            SkinDecorations(
                scene: .underwater(SkinUnderwater(
                    deep: .Skin.Jellyfish.Water.deep,
                    shallow: .Skin.Jellyfish.Water.shallow,
                    ray: .Skin.Jellyfish.Water.ray,
                    bubble: .Skin.Jellyfish.Water.bubble,
                    bells: [.Skin.Jellyfish.Jelly.violet, .Skin.Jellyfish.Jelly.cyan, .Skin.Jellyfish.Jelly.pink],
                )),
                glyphs: [],
                frameCorners: nil,
                // A bubble from every tap.
                tapGlyph: SkinGlyph("○", .Skin.Jellyfish.Water.bubble),
            )
        case .paperGarden:
            SkinDecorations(
                scene: .paper(SkinPaperGarden(
                    sand1: .Skin.Papergarden.Garden.sand1, sand2: .Skin.Papergarden.Garden.sand2,
                    groove: .Skin.Papergarden.Garden.groove, stone: .Skin.Papergarden.Garden.stone,
                    moss: .Skin.Papergarden.Garden.moss, petal: .Skin.Papergarden.Garden.petal,
                    firefly: .Skin.Papergarden.Garden.firefly,
                )),
                glyphs: [
                    SkinGlyph("✿", .Skin.Papergarden.Garden.petal), SkinGlyph("❀", .Skin.Papergarden.Garden.petal),
                    SkinGlyph("✾", semantic(.caution, .accent)), SkinGlyph("〜", palette.stroke),
                ],
                frameCorners: (SkinGlyph("✿", .Skin.Papergarden.Garden.petal), SkinGlyph("❀", semantic(.caution, .accent))),
                tapGlyph: SkinGlyph("✿", .Skin.Papergarden.Garden.petal),
            )
        case .hotaru:
            SkinDecorations(
                scene: .fireflies(SkinFireflies(
                    core: .Skin.Hotaru.Night.core, glow: .Skin.Hotaru.Night.glow,
                    fog: .Skin.Hotaru.Night.fog, tree: .Skin.Hotaru.Night.tree,
                    peak: .Skin.Hotaru.Night.peak, snow: .Skin.Hotaru.Night.snow,
                    water: .Skin.Hotaru.Night.water, pearl: .Skin.Hotaru.Night.pearl,
                    aurora: [.Skin.Hotaru.Night.aurora1, .Skin.Hotaru.Night.aurora2, .Skin.Hotaru.Night.aurora3, .Skin.Hotaru.Night.aurora4],
                )),
                // No loose stickers: the stars are the scene's own, and a
                // glyph drifting over the lake reads as a thing in the sky.
                glyphs: [],
                frameCorners: nil,
                tapGlyph: SkinGlyph("✦", .Skin.Hotaru.Night.glow),
            )
        case .yuki:
            // A window in winter that keeps Yuki's 25 and 5 on the wall clock:
            // see `YukiScene.swift`.
            SkinDecorations(
                scene: .snow(SkinSnow(
                    flake: .Skin.Yuki.Snow.flake, frost: .Skin.Yuki.Snow.frost,
                    hill: .Skin.Yuki.Snow.hill, drift: .Skin.Yuki.Snow.drift, pine: .Skin.Yuki.Snow.pine,
                    moon: .Skin.Yuki.Snow.moon, window: .Skin.Yuki.Snow.window,
                )),
                // No loose stickers and no corner glyphs: the scene grows its
                // own crystals, and a glyph snowflake beside one reads as clip
                // art.
                glyphs: [],
                frameCorners: nil,
                tapGlyph: SkinGlyph("❄", .Skin.Yuki.Snow.flake),
            )
        case .hebi:
            SkinDecorations(
                scene: .arcade(SkinArcade(
                    grid: .Skin.Hebi.Arcade.grid, wall: .Skin.Hebi.Arcade.wall, border: .Skin.Hebi.Arcade.border,
                    snake: .Skin.Hebi.Arcade.snake, snakeBody: .Skin.Hebi.Arcade.snakeBody,
                    food: .Skin.Hebi.Arcade.food, star: .Skin.Hebi.Arcade.star,
                    invader: .Skin.Hebi.Semantic.Success.accent, raider: .Skin.Hebi.Semantic.Danger.accent,
                    pow: .Skin.Hebi.Semantic.Caution.accent,
                )),
                glyphs: [
                    SkinGlyph("▪", accentMark), SkinGlyph("▴", .Skin.Hebi.Arcade.food),
                    SkinGlyph("✦", accentMark),
                ],
                frameCorners: (SkinGlyph("✦", accentMark), SkinGlyph("▪", .Skin.Hebi.Arcade.food)),
                tapGlyph: SkinGlyph("▪", .Skin.Hebi.Arcade.food),
            )
        case .kumo:
            SkinDecorations(
                scene: .sky(SkinSky(
                    night: (.Skin.Kumo.Sky.night1, .Skin.Kumo.Sky.night2),
                    day: (.Skin.Kumo.Sky.day1, .Skin.Kumo.Sky.day2),
                    sunset: (.Skin.Kumo.Sky.sunset1, .Skin.Kumo.Sky.sunset2),
                    cloud: .Skin.Kumo.Sky.cloud, star: .Skin.Kumo.Sky.star, rain: .Skin.Kumo.Sky.rain,
                    sun: .Skin.Kumo.Sky.sun, moon: .Skin.Kumo.Sky.moon,
                    auroraPurple: semantic(.info, .accent), auroraCyan: accentMark,
                )),
                glyphs: [
                    SkinGlyph("☁", .Skin.Kumo.Sky.cloud), SkinGlyph("✦", semantic(.caution, .accent)),
                    SkinGlyph("☾", .Skin.Kumo.Sky.moon), SkinGlyph("✧", .Skin.Kumo.Sky.sun),
                ],
                frameCorners: (SkinGlyph("☁", .Skin.Kumo.Sky.cloud), SkinGlyph("✦", semantic(.caution, .accent))),
                tapGlyph: SkinGlyph("✦", semantic(.caution, .accent)),
            )
        case .hanabi:
            // A valley firing from every barrio at once, after Medellín's
            // Alborada: see `HanabiScene.swift`.
            SkinDecorations(
                scene: .fireworks(SkinFireworks(
                    suits: [
                        .Skin.Hanabi.Burst.red, .Skin.Hanabi.Burst.yellow, .Skin.Hanabi.Burst.green,
                        .Skin.Hanabi.Burst.blue, .Skin.Hanabi.Burst.white,
                    ],
                    spark: .Skin.Hanabi.Burst.spark,
                    star: .Skin.Hanabi.Burst.star,
                    lamp: .Skin.Hanabi.Valley.lamp,
                    hill: .Skin.Hanabi.Valley.hill,
                    haze: .Skin.Hanabi.Valley.haze,
                    smoke: .Skin.Hanabi.Valley.smoke,
                )),
                // No loose stickers: the sky belongs to the powder, and a
                // spark drifting through it reads as a dud.
                glyphs: [],
                frameCorners: (SkinGlyph("✦", semantic(.caution, .accent)), SkinGlyph("✧", accentMark)),
                tapGlyph: SkinGlyph("✦", semantic(.caution, .accent)),
            )
        case .selenia:
            // The chart wheel from `ChartWheel.swift`, turning slowly under
            // the dome `CelestialSphereView` draws.
            SkinDecorations(
                scene: .ephemeris(SkinEphemeris(
                    ink: .Skin.Selenia.Wheel.ink,
                    ring: .Skin.Selenia.Wheel.ring,
                    star: .Skin.Selenia.Wheel.star,
                    elements: [
                        semantic(.caution, .accent), semantic(.success, .accent),
                        .Skin.Selenia.Wheel.air, semantic(.info, .accent),
                    ],
                )),
                glyphs: [
                    SkinGlyph("✦", accentMark), SkinGlyph("☾", .Skin.Selenia.Wheel.star),
                    SkinGlyph("✧", eyebrow), SkinGlyph("⋆", accentMark),
                ],
                frameCorners: (SkinGlyph("✦", accentMark), SkinGlyph("☾", .Skin.Selenia.Wheel.star)),
                tapGlyph: SkinGlyph("✦", accentMark),
            )
        case .glyph:
            // The Glyph Garden theme's flowers: see `GlyphGarden.swift`.
            SkinDecorations(
                // The theme's inks, in the order `GlyphGarden.inkNames`
                // gives them.
                scene: .glyphGarden(SkinGlyphGarden(inks: [
                    .Skin.Glyph.Garden.red, .Skin.Glyph.Garden.deep, .Skin.Glyph.Garden.wine, .Skin.Glyph.Garden.rose,
                    .Skin.Glyph.Garden.pink, .Skin.Glyph.Garden.pale, .Skin.Glyph.Garden.white, .Skin.Glyph.Garden.cream,
                    .Skin.Glyph.Garden.gold, .Skin.Glyph.Garden.mauve, .Skin.Glyph.Garden.violet, .Skin.Glyph.Garden.lilac,
                    .Skin.Glyph.Garden.blue, .Skin.Glyph.Garden.stem, .Skin.Glyph.Garden.leaf, .Skin.Glyph.Garden.moss,
                    .Skin.Glyph.Garden.twig,
                ])),
                // No stickers: the petals that fall are the garden's own.
                glyphs: [],
                frameCorners: nil,
                tapGlyph: SkinGlyph("✿", .Skin.Glyph.Garden.violet),
            )
        case .kaleidoscope:
            // The window is the whole scene. No stickers: loose glyphs
            // drifting across it read as clutter.
            SkinDecorations(
                scene: .kaleidoscope,
                glyphs: [],
                frameCorners: nil,
                tapGlyph: nil,
            )
        case .gatsby:
            SkinDecorations(
                scene: .nocturne(SkinNocturne(
                    night: .Skin.Gatsby.night,
                    dusk: .Skin.Gatsby.dusk,
                    ground: palette.background,
                )),
                glyphs: [],
                frameCorners: (SkinGlyph("◆", accentMark), SkinGlyph("◆", accentMark)),
                tapGlyph: SkinGlyph("✦", .Skin.Gatsby.Gilt.bright),
            )
        case .irie:
            SkinDecorations(
                scene: .velvet(SkinVelvet(
                    stripes: [.Skin.Irie.Stripe.red, .Skin.Irie.Stripe.gold, .Skin.Irie.Stripe.green],
                    leafShade: .Skin.Irie.Leaf.shade,
                    leafLight: .Skin.Irie.Leaf.light,
                    gold: palette.stroke,
                )),
                glyphs: [],
                frameCorners: (SkinGlyph("✦", .Skin.Irie.Stripe.gold), SkinGlyph("✦", .Skin.Irie.Stripe.green)),
                tapGlyph: SkinGlyph("✦", .Skin.Irie.Stripe.gold),
            )
        case .doseWiki:
            // The site is quiet: its page halos, its molecule ring, no sticker
            // field — only a hex node at a glance card's corner and on a tap.
            SkinDecorations(
                scene: .molecule(SkinMolecule(
                    image: .Skin.Dosewiki.molecule,
                    ink: .Skin.Dosewiki.Molecule.ink,
                    halos: [
                        SkinGlow(.Skin.Dosewiki.Halo.top, at: UnitPoint(x: 0.5, y: 0), opacity: 0.16),
                        SkinGlow(.Skin.Dosewiki.Halo.left, at: UnitPoint(x: 0, y: 0.5), opacity: 0.09),
                        SkinGlow(.Skin.Dosewiki.Halo.right, at: UnitPoint(x: 1, y: 0.6), opacity: 0.08),
                        SkinGlow(.Skin.Dosewiki.Halo.bottom, at: UnitPoint(x: 0.5, y: 1), opacity: 0.07),
                    ],
                )),
                glyphs: [],
                frameCorners: (SkinGlyph("⬡", accentMark), SkinGlyph("·", accentMark)),
                tapGlyph: SkinGlyph("⬡", accentMark),
            )
        }
    }
}
