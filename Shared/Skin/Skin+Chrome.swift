import SwiftUI

// The chrome a skin dresses the app in: card edges and glaze, chip corners,
// title treatments, the surface, the type, and gilded buttons.

/// Font family names a skin bundles, by role. `nil` means the system face.
struct SkinTypeface: Equatable, Sendable {
    /// largeTitle · title · title2 · title3 · headline, and navigation titles.
    let display: String?
    /// Chips, badges — small categorical labels, never body copy or data.
    let label: String?
    /// Multiplies the display face's point size: a face set wide (a pixel
    /// face) needs less than the style's size to fit the same line.
    var displayScale: CGFloat = 1
    /// Whether the display face may set a substance's name at card-title
    /// size (`substanceTitle()`). `false` for a script or a storybook hand:
    /// its swashes carry a word the reader already knows ("My Meds") and blur
    /// one they have to read letter by letter ("Psilocybin mushrooms").
    var setsNames = true
}

/// A treated navigation title. Applied through UIKit's appearance proxy by
/// `SkinNavigationTitles` (large titles are drawn by the navigation bar, not
/// SwiftUI) and by `.skinHeroTitle()` on SwiftUI hero titles.
struct SkinTitleOutline: Sendable {
    /// `nil` keeps the label color.
    let fill: Color?
    /// `nil` for no outline. Only the SwiftUI hero draws it — see
    /// `SkinNavigationTitles` for why the bar never strokes.
    let stroke: Color?

    /// The outline for an appearance. It is there to hold a pale fill off a
    /// dark ground, so it is drawn at night only: by day the fill is the
    /// skin's own ink, and an edge in the same ink only fattens the letters
    /// until they close.
    func stroke(in scheme: ColorScheme) -> Color? {
        scheme == .dark ? stroke : nil
    }
    let shadow: Color
    let shadowOffset: CGSize
    /// 0 for a hard drop; larger for a glow.
    let shadowBlur: CGFloat
}

/// A soft card as liquid glass. See ``Skin/cardGlaze``.
struct SkinCardGlaze: Sendable {
    /// The rim's colors, from the top leading corner to the bottom trailing one.
    let rim: [Color]

    /// How much of the card color lies over the material. Enough that the
    /// skin's text roles, gated against the solid card, still clear it over
    /// the brightest glass.
    func tint(dark: Bool) -> Double {
        dark ? 0.64 : 0.55
    }
}

/// The card treatment a skin asks for. See ``ThemedBackground``.
enum SkinSurface: Equatable, Sendable {
    /// `.ultraThinMaterial` in light, the skin's `cardBackground` in dark —
    /// the treatment the app shipped with.
    case glass
    /// Solid `cardBackground` in both schemes, a `strokeWidth` border in
    /// `stroke`, and a hard (unblurred) shadow of `shadow` offset by `shadowOffset`.
    case edged(stroke: Color, strokeWidth: CGFloat, shadow: Color, shadowOffset: CGSize)
    /// Solid `cardBackground`, a 1pt hairline in `stroke` at low opacity, and
    /// a colored `glow` of `glowRadius` — never a black shadow.
    case soft(stroke: Color, glow: Color, glowRadius: CGFloat)
    /// Matte paper: solid fill, a 1pt ink `stroke` at low opacity, no shadow,
    /// and a `grain` tile over the fill.
    case paper(stroke: Color, grain: Color)
    /// Phosphor: a translucent dark fill, a 1.5pt `stroke` in the accent, an
    /// outer `glow` of the same color, and an inner highlight line.
    case neon(stroke: Color, glow: Color)
    /// Frosted glass with no material: a translucent white fill, a white
    /// hairline `stroke`, and a `highlight` line along the top edge.
    case frosted(stroke: Color, highlight: Color)
}

extension SkinGilding {
    /// Chrome-style lettering, top to bottom: bright, a sheen, then a hard
    /// horizon where the reflection breaks, and the foot lit again from below.
    var titleStops: [Gradient.Stop] {
        [
            .init(color: bright, location: 0),
            .init(color: shine, location: 0.28),
            .init(color: mid, location: 0.5),
            .init(color: deep, location: 0.52),
            .init(color: mid, location: 0.78),
            .init(color: bright, location: 1),
        ]
    }
}

/// A gilded button's metal. The foil ramp runs deep → mid → bright → shine;
/// `ink` is the label set on it, gated 4.5:1 against `mid` by
/// `ColorContrastTests`.
struct SkinGilding: Sendable {
    let deep: Color
    let mid: Color
    let bright: Color
    let shine: Color
    let ink: Color
    /// A pinstripe along the foot of a prominent button, left to right.
    /// Empty for none.
    let stripe: [Color]
}

extension Skin {
    /// A dashed inner border inside every card — the site's `.frame::before`
    /// (`2px dashed var(--pink-hot)` inset 6px). `nil` for skins whose cards
    /// are plain surfaces.
    var cardInsetDash: Color? {
        switch self {
        case .elyPink: accentMark
        case .piru, .graphite, .linen, .slate, .tsuki, .astrelia, .jellyfish, .paperGarden, .hotaru, .yuki, .hebi, .kumo, .doseWiki, .substanceWiki, .hanabi, .selenia, .kaleidoscope, .glyph, .gatsby, .irie: nil
        }
    }

    /// Corner brackets in place of a card's edge: the site's `--brackets`.
    /// A panel there has no fill and no outline, only a short square mark at
    /// each of its four corners, and the page shows through it. A treatment
    /// of the edged surface, as the inset dash is. `nil` for skins whose
    /// cards carry a whole edge.
    var cardBrackets: Color? {
        self == .glyph ? palette.stroke : nil
    }

    /// Liquid glass on a soft skin's cards: the card is a tinted material the
    /// scene glows through, under a rim in `rim` from corner to corner. A
    /// treatment of the soft surface, as the inset dash is of the edged one,
    /// and not a surface of its own. `nil` for solid cards.
    ///
    /// Only for a scene whose detail is broad. The material blurs what is
    /// behind the card, so copy stays readable, but it is re-blurred on every
    /// frame the scene moves.
    var cardGlaze: SkinCardGlaze? {
        switch self {
        case .kaleidoscope: SkinCardGlaze(rim: Self.kaleidoscopeLook?.rim ?? [
                .Skin.Kaleidoscope.Glass.dragonfruit, .Skin.Kaleidoscope.Glass.mango,
                .Skin.Kaleidoscope.Glass.orchid, .Skin.Kaleidoscope.Glass.grape,
                .Skin.Kaleidoscope.Glass.dragonfruit,
            ])
        case .piru, .graphite, .linen, .slate, .elyPink, .tsuki, .astrelia, .jellyfish, .paperGarden, .hotaru, .yuki, .hebi, .kumo, .doseWiki, .substanceWiki, .hanabi, .selenia, .glyph, .gatsby, .irie: nil
        }
    }

    /// The corner of a small filled chip that is not drawn by ``SkinChrome``'s
    /// primitives (the white chips on the Library's gradient cards). `nil`
    /// keeps a capsule; an edged skin squares them like every other chip.
    var chipCornerRadius: CGFloat? {
        switch self {
        case .elyPink, .astrelia: 3
        case .paperGarden: 2
        // substance.wiki sets `--radius: 0`, and nothing on ely.pink is rounded.
        case .hebi, .substanceWiki, .glyph: 0
        case .piru, .graphite, .linen, .slate, .tsuki, .jellyfish, .hotaru, .yuki, .kumo, .doseWiki, .hanabi, .selenia, .kaleidoscope, .gatsby, .irie: nil
        }
    }

    /// The navigation large title's treatment. An edged skin fills it and
    /// gives it a hard drop like the site's `h1`; a soft skin gives it a glow.
    /// `nil` leaves the system's plain title.
    var titleOutline: SkinTitleOutline? {
        switch self {
        case .piru, .graphite, .linen, .slate, .substanceWiki: nil
        // The site's `h1`: hot pink at night, near-black in pink mode, with a
        // hard drop (wine at night, hot pink in pink mode).
        case .elyPink: SkinTitleOutline(
                fill: palette.titleFill, stroke: palette.titleStroke,
                shadow: palette.titleShadow, shadowOffset: CGSize(width: 3, height: 3), shadowBlur: 0,
            )
        case .astrelia: SkinTitleOutline(
                fill: palette.titleFill, stroke: palette.titleStroke,
                shadow: palette.titleShadow, shadowOffset: CGSize(width: 3, height: 3), shadowBlur: 0,
            )
        // Soft skins: no outline, the label color, a colored glow beneath.
        // dose.wiki's glow is fuchsia, the halo their wordmark sits in.
        // Selenia's plates are engraved: the title takes the gold itself, with
        // the same glow beneath, so the serif reads as struck rather than set.
        case .selenia: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: .zero, shadowBlur: 16,
            )
        // Hanabi's glow is the menu wordmark's pulsing orange.
        case .tsuki, .jellyfish, .hotaru, .yuki, .kumo, .doseWiki, .hanabi: SkinTitleOutline(
                fill: nil, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: .zero, shadowBlur: 14,
            )
        // The site's `--text-bloom`, the pink its big names sit in, held
        // close to the letters: on a ground this dark a wide glow shows
        // where the bar's label cuts it off, as a faint box.
        case .glyph: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow.opacity(0.6), shadowOffset: .zero, shadowBlur: 5,
            )
        // Ink with a hard sakura drop, no outline: a stamp on paper.
        case .paperGarden: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: CGSize(width: 2, height: 2), shadowBlur: 0,
            )
        // A neon sign: cyan tube, magenta glow.
        case .hebi: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: .zero, shadowBlur: 10,
            )
        // A pale fill by night and grape ink by day, in a halo of the ground's
        // own tone: the title sits straight on the glass and the halo clears
        // it away.
        case .kaleidoscope: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: .zero, shadowBlur: 9,
            )
        // Gold leaf lit from below at night, black ink with a gold halo by day.
        case .gatsby: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: .zero, shadowBlur: 12,
            )
        // A sound-system flyer: gold on a hard green drop at night, green on a
        // hard gold drop by day.
        case .irie: SkinTitleOutline(
                fill: palette.titleFill, stroke: nil,
                shadow: palette.titleShadow, shadowOffset: CGSize(width: 2, height: 2), shadowBlur: 0,
            )
        }
    }

    // MARK: - Surface treatment

    /// How cards and capsules are drawn. The default skin keeps the app's
    /// scheme-adaptive material; an edged skin draws a solid fill with a stroke
    /// and a hard offset shadow; a soft skin draws a solid fill with a hairline
    /// and a colored glow — never a black shadow.
    var surface: SkinSurface {
        switch self {
        case .piru, .graphite: .glass
        case .linen: .paper(stroke: palette.stroke, grain: palette.shadow)
        case .slate: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 10)
        case .elyPink: .edged(
                stroke: palette.stroke, strokeWidth: 2.5,
                shadow: palette.shadow, shadowOffset: CGSize(width: 3, height: 3),
            )
        case .astrelia: .edged(
                stroke: palette.stroke, strokeWidth: 2.5,
                shadow: palette.shadow, shadowOffset: CGSize(width: 4, height: 5),
            )
        case .tsuki: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 14)
        case .hanabi: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 14)
        // `luminousSurface()`: a material, a 1px tinted ring, a colored glow.
        // Frosted rather than soft so the wheel and the sky show through.
        case .selenia: .frosted(stroke: palette.stroke, highlight: palette.shadow)
        // Soft cards, glazed (`cardGlaze`): tinted material in a rim of the
        // glass's own colors. Never `.frosted`: that card has no material, and
        // copy set on a card the scene shows through sharp cannot be read.
        case .kaleidoscope: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 14)
        // The site's panels: flat, no shadow. A card draws its corners and
        // nothing else (`cardBrackets`); a capsule keeps this hairline.
        case .glyph: .edged(stroke: palette.stroke.opacity(0.5), strokeWidth: 1, shadow: .clear, shadowOffset: .zero)
        case .jellyfish: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 18)
        case .hotaru: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 16)
        // Frosted: the cards are panes of the same window, and the snow
        // goes on falling behind them.
        case .yuki: .frosted(stroke: palette.stroke, highlight: palette.shadow)
        case .paperGarden: .paper(stroke: palette.stroke, grain: palette.shadow)
        case .hebi: .neon(stroke: palette.stroke, glow: palette.shadow)
        case .kumo: .frosted(stroke: palette.stroke, highlight: palette.shadow)
        // Their panels: a translucent plum with a top-left radial highlight
        // under a fuchsia hairline; frosted is the nearest of the six.
        case .doseWiki: .frosted(stroke: palette.stroke, highlight: palette.shadow)
        // Their panels: a flat fill inside a one-point hairline, no shadow at all.
        case .substanceWiki: .edged(stroke: palette.stroke, strokeWidth: 1, shadow: .clear, shadowOffset: .zero)
        // Solid lacquer panels in a gold rule: the picture is too busy to read
        // copy through, so it shows between the cards instead.
        case .gatsby: .edged(stroke: palette.stroke, strokeWidth: 1, shadow: .clear, shadowOffset: .zero)
        case .irie: .soft(stroke: palette.stroke, glow: palette.shadow, glowRadius: 14)
        }
    }

    // MARK: - Type

    /// Applied once at the root. `nil` keeps the system default design; this
    /// reshapes every semantic text style in the app without touching call
    /// sites.
    ///
    /// **Must be `nil` for any skin with a custom face in ``typeface``.** A
    /// root `fontDesign` re-derives every SwiftUI font in the tree as a system
    /// font of that design — wrapped custom `UIFont`s included — so the display
    /// face would render only in UIKit's navigation bar and nowhere else.
    /// `SkinTypeTests` enforces the exclusion.
    var fontDesign: Font.Design? {
        switch self {
        case .piru, .graphite, .linen, .slate, .elyPink, .astrelia, .paperGarden, .hotaru, .hebi, .kumo, .doseWiki, .substanceWiki, .kaleidoscope, .gatsby, .irie: nil
        // Glyph is the one skin with both a design and a face, and wants what
        // the rule above warns of: the site is set in one monospace
        // throughout, with only its page names in blackletter. The design
        // makes every SwiftUI font monospace, and the face survives where
        // the site has it, in the navigation bar's large titles.
        case .glyph: .monospaced
        // Selenia sets its plates in system serif — engraved, with Roman
        // numerals on a plate.
        case .selenia: .serif
        // Tsuki is `.rounded` throughout; the jellyfish skin borrows it, and
        // Yuki's ultralight rounded timer is its whole identity.
        // Hanabi's body and numerals are rounded bold.
        case .tsuki, .jellyfish, .yuki, .hanabi: .rounded
        }
    }

    /// Custom families by role. Body copy always stays the system face (with
    /// ``fontDesign``): the CJK body fonts a skin might want run 4–9 MB per
    /// weight, and the app ships in three scripts. Display and label faces
    /// are small and carry most of a skin's character.
    var typeface: SkinTypeface {
        switch self {
        case .piru, .graphite, .linen, .slate, .tsuki, .jellyfish, .yuki, .hotaru, .kumo, .substanceWiki, .hanabi, .selenia: SkinTypeface(display: nil, label: nil)
        // Henny Penny (OFL): storybook lettering that bounces off its
        // baseline and curls at the ends, a Wonderland title page.
        case .kaleidoscope: SkinTypeface(display: "Henny Penny", label: nil, setsNames: false)
        // UnifrakturCook (OFL, 43 KB), the site's `--f-display`, for its page
        // names. Everything else is the system monospace, through
        // ``fontDesign``, standing in for the site's IBM Plex Mono.
        case .glyph: SkinTypeface(display: "UnifrakturCook", label: nil, displayScale: 1.08, setsNames: false)
        // Fredoka (variable, 159 KB) for titles; DotGothic16 (2 MB, includes
        // kana + JIS kanji) for chips and badges. Both SIL OFL, in Piru/Fonts.
        case .elyPink: SkinTypeface(display: "Fredoka", label: "DotGothic16")
        // Astrelia's site sets its titles in Fredoka too.
        case .astrelia: SkinTypeface(display: "Fredoka", label: nil)
        // Fraunces (variable), a soft serif for paper.
        case .paperGarden: SkinTypeface(display: "Fraunces", label: nil)
        // Press Start 2P is set wide; scaled down so a large title fits the bar.
        case .hebi: SkinTypeface(display: "Press Start 2P", label: "Press Start 2P", displayScale: 0.72)
        // Saira (variable, OFL): the squarish geometric sans closest to their
        // wordmark, which the site's font loader hides. Set a touch wide.
        case .doseWiki: SkinTypeface(display: "Saira", label: nil, displayScale: 0.94)
        // Limelight (OFL), a 1920s marquee face, for titles; Josefin Sans
        // (variable, OFL), geometric with deco proportions, for chips.
        case .gatsby: SkinTypeface(display: "Limelight", label: "Josefin Sans", displayScale: 0.9)
        // Shrikhand (OFL): heavy, warm, italic — a Kingston dance flyer.
        case .irie: SkinTypeface(display: "Shrikhand", label: nil, displayScale: 0.88)
        }
    }

    // MARK: - Buttons

    /// Titles cut from gold: the navigation bar's and every SwiftUI hero
    /// title, painted with ``SkinGilding/titleStops`` over a dark drop.
    /// Replaces ``titleOutline``'s fill and shadow at night only: gold leaf
    /// has nothing to shine against on a day sky or on cream, so by day the
    /// title is ``titleOutline``'s ink.
    var titleFoil: SkinGilding? {
        self == .gatsby ? gilding : nil
    }

    /// A metal finish for standalone buttons, drawn by `GildedButtonStyle`
    /// in place of the surface's own button. Cards, chips and capsules keep
    /// the surface: a finish is the one thing a vanity skin adds to the six.
    var gilding: SkinGilding? {
        switch self {
        case .gatsby: SkinGilding(
                deep: .Skin.Gatsby.Gilt.deep, mid: .Skin.Gatsby.Gilt.mid,
                bright: .Skin.Gatsby.Gilt.bright, shine: .Skin.Gatsby.Gilt.shine,
                ink: .Skin.Gatsby.Gilt.ink, stripe: [],
            )
        case .irie: SkinGilding(
                deep: .Skin.Irie.Gilt.deep, mid: .Skin.Irie.Gilt.mid,
                bright: .Skin.Irie.Gilt.bright, shine: .Skin.Irie.Gilt.shine,
                ink: .Skin.Irie.Gilt.ink,
                stripe: [.Skin.Irie.Stripe.red, .Skin.Irie.Stripe.gold, .Skin.Irie.Stripe.green],
            )
        case .piru, .doseWiki, .graphite, .linen, .slate, .elyPink, .tsuki, .astrelia, .jellyfish, .paperGarden, .hotaru, .yuki, .hebi, .kumo, .substanceWiki, .hanabi, .selenia, .kaleidoscope, .glyph: nil
        }
    }
}
