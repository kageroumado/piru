# Skins

A skin is a named visual identity: a palette, a surface treatment, and a type
design. It plugs into the color system in `color/` rather than beside it.

## The shape of it

| Piece | Where | What it does |
|---|---|---|
| `Skin` | `Shared/Skin/Skin.swift` | The registry. One `case` per skin; each accessor switches on `self` and returns an Xcode-generated catalog symbol for that skin's namespace. Also `SkinColorScheme`, `SkinDefaults`. Beside it: `SkinPalette.swift` (the palette and semantic roles), `Skin+Chrome.swift` (`SkinSurface`, typeface, glaze, gilding), `SkinDecorations.swift` (the decoration types and `Skin.decorations`). |
| `SkinStore` | `Piru/Data/Services/SkinStore.swift` | `@Observable @MainActor` singleton. Holds the active skin + the light/dark override, persisted to the app-group suite (`SkinDefaults`). |
| `Theme` | `Piru/Theme.swift` | The five tokens views already use (`accent`, `secondaryLabel`, `background`, `cardBackground`, `inputBackground`) — now computed through `SkinStore.shared.current`. |
| `ThemedBackground` / `CardBackground` / `themeCard` | `Piru/Theme.swift` | The card treatment, branching on `Skin.surface`. |
| `SkinnedRoot` | `Piru/Theme.swift` | Wraps `ContentView` at the root: `tint`, `fontDesign`, `preferredColorScheme`. |
| Appearance settings | `Piru/Views/Settings/AppearanceSettingsView.swift` | The picker. |

**Why computed, not injected.** `Theme.*` has ~1,000 call sites. Observation tracks
a read of `SkinStore.shared.current` wherever it happens inside a `body`, so a
computed `static var` makes every one of them skin-reactive with no edits.
An environment key would have meant touching each site for nothing.

## Colors: a skin is a catalog namespace

Skin colors are generated the same way as every other token — add them to
`color/palette-generator-input.json` under `skin/<id>/…`, run
`generate_colorsets.py`, and Xcode emits `Color.Skin.<Id>.Surface.card` etc.
The generator already turns slashes into real `provides-namespace` folders.
Light, dark and high-contrast slots per skin are the catalog's job, exactly as
for the default; `ColorContrastTests` gates each skin against the same floors.

The default skin (`.piru`) reads the un-namespaced tokens the app shipped with.
`AccentColor` stays hand-authored and untouched.

Author in Oklch, never hex (root `AGENTS.md`). A skin's `text` and `accent`
roles stay split: a color that is a fine mark can still fail as small copy
(the whole reason `semantic/*/text` exists). Measure with `colorimetry.py`.

## What a skin never touches

- **Graphs.** The timeline spine, sparklines and PK charts read `series.color`
  and `Color.primary` with their own opacities and never see `Theme`. Keep it
  that way — a skin dresses the cards around a graph, not the graph.
- **L2 encoding scales** (routes, dose tiers, phases, categories) and
  **L3 identity** (per-substance colors). They carry meaning or belong to the
  user; only the chrome around them changes.
- **Copy.** Strings stay Piru's voice in every skin.

## The skins

| Skin | Source | Surface | Type | Scene |
|---|---|---|---|---|
| Piru | the app's own | glass | system | none |
| ely.pink | `~/Developer/website main` | edged, dashed inset, hard drop | Fredoka + DotGothic16 | stickers |
| Tsuki | `~/Developer/Tsuki` | soft (hairline + lavender glow) | `.rounded` | night sky, sparse, sleeping moon |
| Starfield | `~/Developer/website main/astrelia` | edged | Fredoka | night sky, dense, gold |
| Jellyfish | rocuronium's jellyfish | soft (hairline + cyan glow) | `.rounded` | underwater |
| Graphite | — | glass | system | none — a muted skin |
| Linen | — | paper | system | none — a muted skin |
| Slate | — | soft (slate glow) | system | none — a muted skin |
| Paper Garden (shelved, `Skin.shelved`) | `~/Developer/Origami` + `~/Developer/Kaze` | paper (grain, ink hairline, no shadow) | Fraunces | raked sand around stones, sakura, fireflies at night |
| Aurora | `~/Developer/Hotaru` | soft (lime glow) | system | a northern lake under an aurora that sweeps the whole sky and lies again in the water, Hotaru's fireflies on the near bank; by day the same lake under nacreous cloud |
| Yuki | `~/Developer/Yuki` | frosted (periwinkle hairline + highlight) | `.rounded` | a window in winter keeping the Pomodoro on the wall clock: 25 minutes of snow, crystals and growing frost, then 5 of clear sky and a breathing moon |
| Hebi Arcade | `~/Developer/Hebi` (Neon City) | neon (phosphor stroke + glow) | Press Start 2P (scaled .72) | a perspective grid, pixel stars, a real snake game replayed from a seed, scanlines |
| Kumo | `~/Developer/Kumo` | frosted (translucent, hairline, highlight) | system | a sky by the real clock and season |
| dose.wiki | https://dose.wiki (partner; their CSS tokens, hue 326/318) | frosted (fuchsia hairline + highlight) | Saira (scaled .94) | their page halos and molecule ring, one node pulse |
| Selenia | `~/Developer/Ecliptica` (the folder keeps the pre-rename name) | frosted (gold hairline + glow) | system **serif** | an engraved chart wheel turning under a still dome |
| Hanabi | `~/Developer/Hanabi` (the co-op card game) | soft (warm hairline, lamplight glow) | `.rounded` | the night a whole valley lights its own fireworks, after Medellín's Alborada: a hillside of house lights, powder going up from every barrio at once, shells from the street opening over the ridge |
| Kaleidoscope | Reformer on ely.pink (its fold, its seed words, its two engines) | soft, **glazed** (tinted material, a rim in the light's colors, a glow) | Henny Penny | beads of colored light in a folded space, seen through a ring of mirrors. Its colors travel round the whole wheel, or sit where a person puts them, and the app's palette goes with them. The one scene drawn by a Metal shader, the one with controls of its own in the Skins sheet, and the one with no stickers |
| Glyph | `~/Developer/tools/glyph-garden-theme` (the Glyph Garden Discord theme) for the scene and the colors, `~/Developer/web/ely-ascii` (ely.pink) for the chrome | edged with no shadow, **bracketed**: a card has no edge, only a square mark at each corner | system monospace throughout (`fontDesign`), UnifrakturCook for page names | a garden grown out of characters: a bed of flowers along the bottom with Iris sanguinea standing over it, wisteria hanging from the top, loose petals falling, all of it in a slow wind. Sold; ely.pink (the site as it was) stays free |
| substance.wiki | https://substance.wiki (partner; their black ground, paper ink, cyan and signal lime) | edged (1pt hairline, no shadow, `--radius: 0`) | system | none — nothing moving, by their design |
| Gatsby (vanity) | — | edged (1pt gold rule, no shadow), **gilded buttons** | Limelight in gold foil + Josefin Sans (label) | still: a supercar under a skyline — night in dark mode, dusk in light |
| Irie (vanity) | — | soft (gold hairline + green glow), **gilded buttons** with a tricolor foot | Shrikhand (scaled .88) | still, two scenes: tab roots get a record-label sunburst in the tricolor from a ringed gold sun, framed by gold-leaf fan leaves; pushed screens and sheets get a crocheted tam's stitch rows clearing toward the middle. The tricolor pinstripe runs down the right gutter of both |

A scene can draw a pushed screen or a sheet differently from a tab root:
the backdrop reads `isPresented` (latched, so a screen keeps its look while it
slides away) and hands it to the renderer as `presented`. Gatsby covers its
picture with stained glass there; Irie swaps the canopy for the knit.

**The vanity tier** (`SkinTier.vanity`, $29.99 each, covered by the
unlock-all like every skin) is priced on finish rather than motion. Its scenes
are pictures: `SkinScene.isStill` keeps the backdrop's clock paused, so they
cost one draw and nothing after. What they add is `Skin.gilding`, a metal
finish that `skinButtonStyle` draws in place of the surface's own button, and
that `skinProminentFill(in:)` lends to a hand-built call to action (the Log
sheet's Record button). A finish is not a seventh surface: cards, chips and
capsules keep one of the six.

Gatsby's titles are gold foil (`Skin.titleFoil`): the navigation bar paints
them with a one-line pattern color of `SkinGilding.titleStops`, since UIKit
titles take a color and never a gradient, and `.skinHeroTitle()` uses the same
stops as a SwiftUI gradient. Its two backgrounds (`skin/gatsby/night`,
`skin/gatsby/dusk`) are supplied art, and its fonts, like every bundled face,
are SIL OFL with the license beside them in `Piru/Fonts`.

Hanabi's five card suits **are** its semantic pairs — red → danger, yellow →
caution, green → success, blue → info — the move dose.wiki makes with its
dose-tier ramp, so a Piru warning reads in the family a player already knows.
Its accent stays the game's own blue rather than the 花火 wordmark's gold: the
gold measures 0.053 Oklab dE from the yellow suit, while the blue holds 0.131
from the blue suit. Light mode gates the accent and the blue suit onto the same
color (0.03 dE) unless the suit is seeded a step deeper, which is why its
`semantic/info` seeds differ by mode.

**A second Astrelia was built and deleted (2026-09-22).** The iOS app has its
own design language — near-black and periwinkle with 1px rings, against the
site page's lit steel-blue and 2.5px sticker borders — so it looked like a
distinct skin on paper. It was not: Starfield already holds the starry ground,
and their accents measure only 0.093 apart. Palette alone does not make a
second skin out of one product. Note for whenever a skin is dropped:
`SkinProducts.all` filters the catalog, so removing one also means removing
its product from `StoreKit/Skins.storekit` — `SkinShopTests` asserts the two
agree and catches it immediately.

**A Metal shader in a scene: Kaleidoscope is the pattern.** Its picture is
`KaleidoscopeField`, a rectangle with a SwiftUI `colorEffect`
(`Kaleidoscope.metal`), set under the canvas *inside* the backdrop's existing
`TimelineView`. That is the only way a shader belongs here: no second clock,
and `SkinPower` and Reduce Motion govern its frames as they govern the
canvas's. Three rules it follows:

- **Reduce every moving input on the CPU, in `Double`.** The backdrop's clock
  is seconds since 2001, about 8e8; a 32-bit float that large steps in units
  of a minute. `KaleidoscopeMotion` wraps each periodic value to a small range
  before narrowing it, and the shader never sees the time.
- **Mind the domain on a tall phone.** `aspect` is about 0.46, so an `x`
  scaled by it spans under one unit: a noise frequency in the single digits
  gives two or three cells across the width, the field goes one-dimensional
  and paints parallel diagonal lines that read as scratched glass. The fix is
  frequency, not opacity. Kaleidoscope sidesteps it by spanning the long side.
- **A shader scene never takes `.frosted` cards.** That card has no
  material, and copy on a card the scene shows through sharp cannot be read.
  Kaleidoscope's cards are soft and glazed (`Skin.cardGlaze`): a tinted
  material, so the scene behind is blurred to a glow. Solid cards over it
  read as slabs laid on the glass, out of place.
- **Quiet the scene behind a pushed screen or a sheet.** Those screens set
  headings, charts and footnotes straight on the ground. `KaleidoscopeField`
  keeps 30% of its strength there (`presentedShare`); a tab root, where
  everything sits in cards, carries it whole.

Hanabi's five card suits **are** its semantic pairs — red → danger, yellow →
caution, green → success, blue → info — the move dose.wiki makes with its
dose-tier ramp, so a Piru warning reads in the family a player already knows.
Its accent stays the game's own blue rather than the 花火 wordmark's gold: the
gold measures 0.053 Oklab dE from the yellow suit, while the blue holds 0.131
from the blue suit. Light mode gates the accent and the blue suit onto the same
color (0.03 dE) unless the suit is seeded a step deeper, which is why its
`semantic/info` seeds differ by mode.

**Selenia's accent is not the color its own `Theme` uses.** Selenia and the
Astrelia app were both ported from Astrolabe and share periwinkle `oklch(0.781 0.111 261.1)`,
so a faithful seed would have landed on a color two of the author's apps
already wear. Selenia takes the icon's engraved gold `oklch(0.829 0.097 86.1)` instead — its
own astrology tint, and 0.214 from that periwinkle. Its semantics are its four
elements, with one substitution: air (`oklch(0.887 0.113 94.2)`) sits 0.062 from the gold, so
caution takes fire and danger takes the chart's hard-aspect red.

Light modes for Tsuki, Starfield, Jellyfish, Hanabi and Selenia are invented —
a moonlit lavender day, a dawn sky, a shallow lagoon, a valley at first light and
the chart engraved on vellum — since their sources are dark only; every one is gated by `ColorContrastTests` like the rest.

## Surfaces are closed

Six surfaces exist (glass, edged, soft, paper, neon, frosted) and that is
the set: every surface touches `ThemedBackground`, `CardBackground`,
`themeCapsule`, the chips, the buttons, the Library card edge and the session
envelope, and verifying a new one across all of that is more than a skin is
worth. A new skin picks one of the six. (Decided 2026-09-08.)

A skin may carry a *treatment* of its surface that only `ThemedBackground` and
`CardBackground` read: ely.pink's inset dash on the edged card
(`cardInsetDash`), Glyph's corner brackets on the edged card (`cardBrackets`:
the card loses its stroke, its fill drops to .86 of a card color that is the
ground's own, and a square mark is drawn at each corner of its box whatever
its shape; capsules keep the surface's hairline), Kaleidoscope's glaze on the
soft one
(`cardGlaze`). Chips,
buttons, capsules and the rest follow the surface unchanged, so there is
nothing further to verify.

## Adding a skin

1. Palette: seed `skin/<id>/…` in `color/build_skin_palettes.py`, as an
   Oklch `(L, C, h)` tuple, a ported app's own values converted at five decimals — it
   fits each seed's chroma to Display P3, gates text 4.5:1 and marks 3:1 against
   the skin's own card with luminance read from the P3 components, and writes
   Oklch into `palette-skins.json`; then `build_generator_input.py` and
   `generate_colorsets.py`.
2. `Skin`: add the case, its name/tagline, a `SkinPalette` from the generated
   symbols, `surface`, `fontDesign` / `typeface`, `decorations`.
3. `translate_catalog.py`: the name and tagline.
4. A paid skin: its product in `StoreKit/Skins.storekit` (`SkinShopTests`
   fails until the two agree) and in App Store Connect, with a review
   screenshot and territory availability, or it never loads in TestFlight.
5. Nothing else. `ColorContrastTests` iterates `Skin.allCases`; the picker
   lists them.

## Form: `Piru/Views/Components/SkinChrome.swift`

Color is `Theme`'s; shape, stroke and shadow are this file's. Three primitives,
each branching on `Skin.surface`:

- `skinButtonStyle(_:)` — every standalone action. Glass skins keep
  `.glassProminent` / `.glass`; edged skins get `EdgedButtonStyle`, a sticker
  whose press sinks onto its hard shadow. Never write `.buttonStyle(.glass…)`
  directly again; the modifier is the one place the split lives.
- `skinChip` / `skinOutlineChip` — the badge grammar under `capsuleChip`,
  `heroChip`, `ROAPill`. A capsule tinted at 0.10 under glass (never higher —
  a color on a tint of itself asymptotes around 4.5:1 in dark mode), a stroked
  square on the input surface under an edge. Takes a text style, not a `Font`,
  so the edged branch can set the skin's label face.

Six surfaces: `.glass` (the default's material — Piru, Graphite), `.edged`
(solid, stroke, hard offset shadow — ely.pink, Starfield), `.soft` (solid,
1pt hairline at low opacity, a colored glow, never a black shadow — Tsuki,
Jellyfish, Hotaru, Yuki, Slate), `.paper` (matte, ink hairline, no shadow, a
grain tile — Paper Garden, Linen), `.neon` (translucent dark fill, 1.5pt phosphor stroke, outer
glow, inner highlight — Hebi Arcade) and `.frosted` (translucent white,
white hairline, a top highlight, no material — Kumo, so the sky shows
through). Buttons: `SoftButtonStyle` (glow brightens on press),
`PaperButtonStyle` (fill darkens), `NeonButtonStyle` (the tube fills).
Textures come from `SkinTextures`: a 96pt grain tile and a 1×3 scanline tile
rendered once per appearance and painted by tiling, one fill per frame.

## Type: `Piru/Extensions/Font+Skin.swift`

Two roles. **Display** (`largeTitle` … `headline`, and UIKit navigation titles
via the appearance proxy) takes `Skin.typeface.display`; **label** (chips,
eyebrows) takes `Skin.typeface.label`. Body copy is always the system face —
the CJK body fonts a skin might want run 4–9 MB per weight, and the app ships in
three scripts.

Fonts are built through UIKit (`UIFontDescriptor` family + weight, scaled by
`UIFontMetrics`) and wrapped, never `Font.custom`: on device, `Font.custom` and
`UIFont(name:)` both missed this variable font's named instances on first
render while the descriptor resolved them.

`Skin.fontDesign` (a root `.fontDesign`) is **exclusive with custom faces**: it
re-derives every SwiftUI font in the tree as a system font of that design,
wrapped custom faces included, so only the UIKit nav bar would show the display
face. A skin picks one or the other; `SkinTypeTests` enforces it.

Call sites say `.font(.piru(.headline))`; the helper hands back the plain system
style for non-display styles and for skins without a display face, so it is safe
anywhere. The few hand-sized hero titles (Library card titles, the substance
hero, the inventory readout) use `.font(.piru(size:weight:design:relativeTo:))`
instead of `.system(size:)`. Custom fonts are scaled by `UIFontMetrics` for a style, so
Dynamic Type keeps scaling them. Families live in `Piru/Fonts/` with their OFL
texts and are declared in `Piru/Info.plist` (`UIAppFonts`); `SkinTypeTests`
checks the bundle actually registers what each skin names.

## Widgets

`PiruWidget/WidgetColors.swift` resolves through `Skin.current`, which in the
extension falls back to the persisted app-group choice, and `SkinStore.setSkin`
reloads widget timelines so they re-render on a change. The Live Activity is
untouched: it draws per-substance colors (L3) on the system's Lock Screen
surfaces and carries no skin chrome.

## Decorations: `Piru/Views/Components/SkinBackdrop.swift`

The modifier and its glyph and garden atlases are in `SkinBackdrop.swift`; the per-frame drawing is `SceneRenderer.swift`, the seeded RNG `SeededRNG.swift`, and the frame corners, tap trail and hero title `SkinFlourishes.swift`.

Every screen root says `.skinBackdrop()` instead of
`.background(Theme.background)`; for a skin whose `Skin.decorations` is
non-nil (and the Appearance toggle is on) that is the background color plus
**one `Canvas` on one `TimelineView` clock** (30 fps, paused under Reduce
Motion) that draws the skin's `SkinScene` and then its glyph stickers. One
draw pass per frame per screen, however much is in it — the phone froze once
when this was many animated views instead.

Everything is a pure function of `(size, time)` from a seeded RNG: a screen
looks the same every time, and nothing keeps a history buffer. Rules from
rocuronium's jellyfish: glows are radial gradients that reach zero alpha at
their edge, never `.blur`/`.shadow` filters, and over dark water they
composite `plusLighter` (additive) so a color reads as emitting, not paler.

- `.stickers` (ely.pink): warm glow, dotted ground, the full glyph field on a
  jittered grid (~one per 110pt cell) that bobs, sways, twinkles and turns.
  Blinkies were tried and dropped: text in the background competes with text
  in the content.
- `.nightSky` (Tsuki, Starfield): nebula glows, a haloed starfield with
  per-star twinkle and drift in three size tiers (the brightest get four
  points), Tsuki's sleeping crescent moon with a breathing glow, a thinner
  glyph field.
- `.underwater` (Jellyfish): a night dive in the dark (faint soft-edged
  moon rays, caustic ripples near the surface, depth fog, blooms) and a
  sunlit deep in the light; twinkling plankton, rising bubbles, a vignette so
  the edges read as glass; and the cast of `SkinJellies.swift` swimming up —
  rocuronium's five mascots (Remi, Bitjelly, Koko, Aurora, Sparkler, ported
  with permission; their colors are their own palette, art rather than
  UI roles) and Piru's own jelly. Each is a pure function of `(time,
  motion)`: the bell pulses on rocuronium's contraction curve, tentacles
  *lag* the bell by evaluating the swimmer's closed-form motion in the past,
  and roots are sampled off the hem the bell is drawing that frame, so
  nothing floats free. Species are cast by seeded draw; the small ones are
  far, dimmer, faceless, and sink into the fog.
- Tsuki's moon is the app icon's own crescent (`skin/tsuki/moon` imageset,
  lifted from the icon with its glow and face by
  `build_skin_palettes.py`'s sibling scratch script; the mask is the fitted
  outer and bite circles), drawn by the canvas with a breathing halo.

- `.paper` (Paper Garden): Origami's washi gradient and grain, Kaze's fine
  rake bending around two stones with concentric rings, the stones with
  their gradient and moss, sakura petals on Kaze's fall, its fireflies (with
  their blink keyframes) after dark, its vignette floored at .5.
- `.fireflies` (Aurora, from Hotaru — the case and raw value keep the app's
  name, only the picker says Aurora; `AuroraScene.swift`): a lake in the north
  on a clear night, after aurora photographs (the arc that sweeps up out of
  the mountains, the lake that mirrors it, spruce in silhouette). `AuroraLand`
  holds the land as functions of the screen: a range with one great peak and
  snow on its high ground, wooded hills down to the water, a near bank with
  five spruce framing the view. Two curtains: the arc, and a far band low
  behind the peaks. **A curtain is drawn in two parts that are each smooth on
  their own**: a row of quads carrying the color from crown to hem (each
  quad's gradient square to its hem: straight up and down, a climbing curtain
  comes out as a staircase; quads are whole points wide so no seam shows),
  then one conic gradient over the sky with `.destinationIn`, turned about a
  point under the horizon, which is the rays, fanning as they rise. Rays
  drawn into the quads come out as bars. The lake gives the curtains back at
  half height without rays, under the range's own reflection, broken by
  ripple dashes. `AuroraNight.activity` runs a substorm on a seven-minute
  cycle from the clock alone: a slow brightening, a breakup in a few
  seconds, a hold, a slow recovery; it sets brightness, how deep the rays
  cut, how far the arc folds, and the rose fringe at the hem. Hotaru's
  fireflies (the shader's blink, `pulse²·flicker`) keep to the bank. By day
  (the invented one) the sky is nacreous cloud, the daytime thing that looks
  like an aurora: wisps of four soft ellipses a little apart, squashed by
  the context's transform, banded rose, apricot, teal and violet, and
  mirrored in the lake; mist on the water; pollen for fireflies. No loose
  glyph stickers.
- `.snow` (Yuki, `YukiScene.swift`): a window in winter that keeps Yuki's
  Pomodoro on the wall clock (`YukiSession`): from the hour and the half hour
  it snows for 25 minutes, then clears for 5. While it snows: three depths of
  flakes, the nearest of them real crystals (six arms alike, the side branches
  placed from each one's seed), snow settling on two hills and a stand of
  pines, frost ferns growing in from the top corners of the glass, and the
  cabin's window lit. When it clears: no snowfall, stars and a full moon (a
  low sun by day), glitter on the fresh snow, the frost drawing back, and the
  moon's halo breathing in for 4 s, held for 2, out for 4, which is the
  breathing the app walks a break through. Cards are frosted, so all of it
  goes on behind them; the crystals are at half strength for that reason.
  No glyph stickers and no corner glyphs: a glyph snowflake beside a drawn
  crystal reads as clip art.
- `.arcade` (Hebi): a perspective floor scrolling toward the viewer in the
  wall and border colors, 2×2 pixel stars, a snake walking a seeded random
  walk on a 12pt grid one step every .16 s with the game's glow ladder, its
  food blinking ahead of it, scanlines and a vignette. The round played over
  it (`ArcadeGame`) carries Hebi's own rules (`ArcadeHebi.swift`): its four
  foods as the snake's fruit, its combo on what the player shoots down, its
  power-ups as capsules, and Maze, Battle and Time Attack as waves 3, 6 and 8
  of every ten. The backdrop's own round stays classic.
- `.molecule` (dose.wiki): the site's four page halos breathing on slow
  phases (`drawGlows`), their logo as a template image tinted with the skin
  ink at 5–7% behind the right half of the screen, and one bloom walking the
  ring's six outer vertices. The semantic pairs are their dose-tier ramp
  (threshold green, light blue, moderate amber, heavy red), so a Piru warning
  reads in the family a dose.wiki reader knows. The logo is their mark: it
  ships only with their okay.
- `.sky` (Kumo): `SceneClock` reads the wall clock each frame; the sky is
  Kumo's night / day / sunset stops lerped through dawn (5–7) and dusk
  (17–20), light mode kept to the day family and dark to the night family;
  a sun or moon on an arc; its 80 stars; its three cloud layers on their own
  speeds; snow in Dec–Feb and rain in Mar–Apr and Oct–Nov with its particle
  numbers; the night aurora band.

- `.fireworks` (Hanabi, `HanabiScene.swift`): a valley firing from every
  barrio at once, after Medellín's Alborada (the midnight that opens
  December; the reference photos are from the night of 2026-11-30). There is
  no stage and no one show. `HanabiValley` lays the hillside out once in its
  own unit square: about two thousand lamps in rows, as streets along a slope
  run, thinning at the ridge, dark in three ravines and three wooded hills,
  with two avenues winding through; and 46 barrios, placed only where the
  hill is built on. A frame only places them: lamps are batched into fifteen
  paths (three colors, five groups twinkling out of step). Each barrio fires
  on its own period, and what it sends up is dealt from the cycle's number:
  a shell that pops over the roofs, a volador, a volcán, a string of
  crackers, or a red bengala inside the cloud of its own smoke. Every 5.2 s
  a shell goes up from the street below and opens over the ridge
  (chrysanthemum, willow, peony or dahlia). `HanabiNight` sets how hard
  all of it goes, from the clock alone: a floor that breathes, the hour
  striking (it builds for 40 s before each hour, holds 100 s, dies away over
  150 s), and no let-up at all for the first two hours of December 1.
  **Every star is a streak, never a dot**, spread over a sphere so the burst
  fills its disc: a ring of dots reads as a dotted circle, which is what the
  first device look of the old scene showed. A star's fade is three stroked
  lengths, not a gradient per star. Smoke is a radial gradient, squashed by
  the context's transform for the long banks. By day (the invented one) it is
  the alborada the night is named for, first light: the hill as spurs
  standing out of mist, most lamps off, and only what shows against a pale
  sky (shells, smoke threads, tinted smoke). No loose glyph stickers: a
  spark drifting through this sky reads as a dud.
- `.glyphGarden` (Glyph, `GlyphGarden.swift`): the Glyph Garden Discord
  theme (`~/Developer/tools/glyph-garden-theme`), grown behind the app.
  Every flower is characters on a 4 by 6 grid: digits fill the petals,
  `| / - \` make stems and leaves, dots are the anthers. **The plants are
  not drawn in Swift.** `design-system/glyph-garden/export.mjs` imports the
  theme's own `src/glyph.js` and `src/flowers.js`, grows each plant of its
  bed, the hero iris, a strip of grass, the wisteria's vine and each of its
  racemes, and a tile of loose petals, cuts each to its bounds and writes
  `GlyphGardenData.swift` (generated; change the script or the theme and
  run it again). A cell is four characters: its glyph, the glyph of the
  theme's second frame (three cells in ten change), its ink, its level.
  `GardenAtlas` bakes each piece twice (once a frame) into a picture, with
  the theme's two blurred copies under it for the glow in the dark, and a
  frame only places pictures: a plant turns about its root in a wind that
  comes in gusts (`GlyphGarden.wind`, a taller plant gives more), a raceme
  swings from its hook like a pendulum, the petal tile slides down and
  round, and each piece trades its two frames about once a second in its
  own time, so the digits flicker without the garden blinking as one.
  About ninety image draws a frame at 20 frames a second.
  **It is set smaller and closer than the theme** (`unit` is the width over
  520, `GlyphGarden.spacing` .66): the theme spaces its bed for a chat
  window, and at its own size a phone shows three flowers, each half the
  screen wide. **Every stem is 96 points longer than the theme's** (`LIFT`
  in the exporter), because an app's tab bar and accessory stand where the
  theme has only a text box, and a head must clear them. The 17 inks are
  the theme's `P` (`garden/…` in the palette). **The light side is invented,
  a herbarium sheet, and it took three things to stop it reading as an empty
  page with a line drawing at its foot** (Ely: "the contrast is low and the
  background feels much empty"). The inks are remapped, not darkened
  (`_pressed` in `build_skin_palettes.py`): a share of a bright ink's
  lightness makes mud of the pale ones, so each is set between .36 and .52
  by how light it was among the others and given a print ink's chroma. Each
  cell is laid down first as a stain of its ink, run soft, so a petal is a
  wash of color with bold digits over it (`GardenPicture`; no glow by day).
  And the paper is drawn (`drawGardenPaper`): ruled in dots with a cross
  every fifth, a lilac wash coming down from the wisteria and a green one
  rising from the bed. The ruling does not follow the tilt: it is the paper.
  No stickers. Tilt slides the bed and the wisteria as two depths.
  **Glyph's chrome is ely.pink's and is the opposite of the app's usual
  card**: panels with no outline, four short square brackets, one monospace
  everywhere, blackletter only for the big names. So Glyph is the one skin
  with both a `fontDesign` and a display face, and wants the side effect the
  rule against that warns of: the design turns every SwiftUI font monospace,
  and the blackletter survives only where UIKit draws it, the navigation
  bar's large titles, which is where the site has it. `SkinTypeTests` names
  the exception. Look at the source rendered before porting its look: the
  chrome was built once from the site's CSS alone, and missed it.
- `.ephemeris` (Selenia): `ChartWheel.swift` as a backdrop, drawn as a whole
  plate — six concentric rules, **a full 360° of degree marks** with every
  fifth one long, twelve sign sectors carrying their own zodiac glyph and an
  element tick, the seven classical planets each at its own longitude on its
  own period, and the aspect chords breathing on long phases, all over the
  still dome `CelestialSphereView` turns and a bloom that lights the plate
  from its middle. One revolution every twelve minutes: slow enough to read as
  still, which is what an instrument should do.
  - The 360 marks are **one `Path` with 360 subpaths**, so the whole ring is a
    single stroke call. A wheel that stops short of the full circle stops
    being an instrument, and drawing them one at a time would not be worth it.
  - Type on the wheel comes from ``WheelAtlas``, the same trick ``GlyphAtlas``
    uses: `Text` cannot cross into the nonisolated renderer, so the twelve
    signs and seven planets are baked to images on the main actor once per
    appearance and blitted. **Every symbol carries U+FE0E**, the text
    presentation selector — without it the zodiac codepoints default to emoji
    on iOS and the wheel comes back with twelve filled purple tiles on it.

- `.kaleidoscope` (Kaleidoscope): colored light in a folded space, seen
  through a ring of mirrors, drawn by `Kaleidoscope.metal`. The canvas over
  it draws nothing: no stickers, no corner glyphs, no tap glyph, because
  loose glyphs over the light read as clutter.
  - **Two engines, as Reformer on ely.pink names them.** *Fractal* is one
    fold, repeated (`p = |p| / p.p - c`, the Kali set), with the light summed
    along each line of sight, ten samples deep, each depth in its own color.
    The volume rendering follows Star Nest by Pablo Roman Andrioli, which is
    under the MIT License and listed in About. *Halls* is an endless building
    drawn in its edges only.
  - **A seed word grows the pattern.** `KaleidoscopePattern` reads a word
    letter by letter the way Reformer does, so the same word grows the same
    fold in both. The word is `piru` as the skin comes.
  - **Only small shapes are drawn.** A filament met after few folds is a ball
    as wide as the cell, and from inside the cell that is a cloud over a
    third of the screen. The shader carries how far the folds have stretched
    space and counts a jump by the size it is seen at (`tooLarge`,
    `smallEnough`). What is left is beads and dust.
  - **The eye flies a line that is looked for.** A fold's space is lace in
    some places and solid in others. `KaleidoscopeFlight.plan` runs the
    scene's own arithmetic on the CPU down a few dozen lines and keeps the one
    where the lit share stays near a quarter. A fold that is a few sparks at
    the scene's exposure is turned up, to a lower share (`sparseShare`): that
    much dust at a quarter of the screen is a carpet. The plan carries the
    arithmetic it was made for and is made again when that changes.
  - **The colors travel, and the app goes with them.** The light is an arc
    of 60 degrees of the hue wheel (`KaleidoscopeLight`) that laps the wheel
    in half an hour, or holds at a hue a person picks. `KaleidoscopePalette`
    seeds the whole app palette from that hue in Oklch and gates it on the
    device against the same WCAG floors the catalog builder uses, in all four
    appearances; `KaleidoscopeTint` steps it four degrees every twenty
    seconds. The accent leads the light and steps over danger's red. The
    semantic colors do not travel. The extensions read the resting palette
    from the catalog.
  - **It costs what the other scenes cost, and no more.** One shaded pixel to
    a point, scaled up. Under four or six mirrors the scene is run for one
    wedge and `kaleidoscopeRing` fills the picture from it
    (`KaleidoscopeWedge`): a sixth of the folds with six. It runs at 24
    frames a second from a wedge and 15 drawn whole, and Low Power halves
    both. Every frame also makes each glass card over it blur again, in any
    skin, which no shader can make cheaper.
  - **It never follows tilt, and never scrolling.** Tilt needs a frame rate
    and a sharpness that old phones cannot carry. A flick would spin the
    whole picture in a fraction of a second, and a full-screen pattern
    changing that fast is a seizure risk. Only the clock moves it, slowly.
  - **The fractal has no lines.** Threads along the folds' creases were
    drawn and taken out again: the beads are the picture. Halls keeps its
    lines, which are all it is.
  - **Blur is for reading.** A person can soften the picture behind the
    page. At its most the beads lose their edges and stay beads; more than
    that is a wash of color, which reads no better.
  - The picture's center is the exact middle of the screen. It is quieter
    across the top fifth, where the status bar and the large title sit
    straight on it, and the title's halo is the ground's own tone for the
    same reason: Henny Penny is a thin face.
  - Time zero is the frame Reduce Motion holds.
  - **Its controls live in the Skins sheet**, under the carousel and its
    button, so a change shows in the card and on the app behind the sheet as
    it is made: Shifting Colors or Custom Colors (a hue wheel, a hex code,
    beads), the engine, the seed, the mirrors, and the sliders.

**Muted skins** (Graphite, Linen, Slate) have `decorations == nil`: palette,
surface and type only, nothing moving, for people who want none of it.
substance.wiki is `nil` for a different reason — their site has no motion, so
a scene would be Piru's invention rather than theirs. Two
night skies never share a star map: `SkinNightSky.seed` differs per skin.

**Parallax.** `SkinMotion` low-pass filters the accelerometer into a gravity
estimate, then into a resting reference, and reports the deviation as a tilt;
every layer slides opposite the tilt scaled by its depth (rays far, small
jellies farther than big ones, bubbles by size, stars by tier, the moon
nearest) — the window into the aquarium. Zero on the simulator, on the Mac,
and under Reduce Motion; the accelerometer runs at 20 Hz only while a
backdrop is on screen. Never the fused `deviceMotion` feed: it keeps the
gyroscope powered for as long as the skin is showing, and the parallax only
needs which way is down.
The accelerometer reports in the device's frame and the scene slides in the
screen's: `SkinMotion.Facing` turns one into the other by the scene's
interface orientation (asked twice a second, the reference started again when
it changes). Without it a screen on its side, an iPad or an iPhone Duo's inner
screen, takes a lean to the left as a lean forward and barely moves.

**What a frame costs.** Measured on the native macOS build idling on the
Journal under Jellyfish (Instruments, SwiftUI template): the scene's own
drawing is about a third of each frame; the SwiftUI transaction around it,
the display-list build and the Core Animation commit are the rest, and the
transaction also evaluates every `ForEach` evictor in the screen (~22 on the
Journal) whether or not the rows changed. So the frame *count* is the lever,
not the draw code: on the simulator the animated skins idle at 5–9 % of a
core (Jellyfish, Hotaru, Starfield and Hebi at the top) against 0 % for a
static skin, and every fps removed is proportional. The policy in
`SkinBackdrop`: 30 fps (stickers 20), halved under Low Power Mode, stopped at
a serious thermal state (`SkinPower`), stopped when the screen is not on top
of its stack, and stopped the moment the app is backgrounded (scene phase).
Hebi's snake is a cached tape, one array read per frame, rather than a
replay of every step before it. Two things were measured and rejected:
hosting the canvas in its own hosting controller (the display link still
reached the screen's evictors, plus a layout pass per tick), and caching the
water's static gradients (3 % of the draw; the eight jellies are two thirds).
Known and open: on macOS, state restoration can rebuild a scene with no
window behind it, and that scene reports `.active` and ticks at full rate.

Graph code that *fills* with `Theme.background` (dot rings, fades) is
untouched — it never went through `.background()`.

Two more flourishes live in the same file, both keyed off `Skin.decorations`
and the Appearance toggle: `.skinFrameCorners()` puts the site's ✧ / ♡ pair on
a glance card's top-right and bottom-left edges (glance cards only — on a
dense row they would collide with text), and `.tapTrail()` at the root spawns
a ♡ that floats up and fades from every tap (a simultaneous gesture, so
buttons and scrolling never see it). `.skinHeroTitle()` is the site's `h1`
for a SwiftUI-drawn title: fill in the mark color, a near-black outline
(eight zero-radius shadows — SwiftUI cannot stroke text) and a hard dark-wine
drop. The UIKit large title gets the same treatment through the appearance
proxy (`Skin.titleOutline`, tokens `skin/<id>/title/{stroke,shadow}`).

## The edged card, in full

Under `.edged`, `themeCard` draws: the hard offset shadow, the solid card
fill, the stroke, and the site's `.frame::before` — a dashed inset border in
`Skin.cardInsetDash` (`themeCapsule` skips the dash; a dash inside a pill
reads as a broken ring). The Library / Search gradient tiles
(`FamilyGradientCard`) get the stroke and hard shadow too, and every small
tinted chip drawn outside the chip primitives takes `skinChipShape()` — a
capsule, or the skin's 3pt square — so nothing on an edged screen is still a
pill. `themeCapsule` (search fields) squares to the input radius.

**A skin never changes a container's shape.** Cards keep the radius their
caller asked for (22 for cards, 16 for the timeline envelope, 18 for tiles),
so what nests inside keeps nesting; skins change fill, edge and shadow only.
Chips are not containers and may square.

**Contrast is gated on the page background too.** Hour labels, gutter marks
and eyebrows sit on the background, not a card, so `build_skin_palettes.py`
pushes every text role until it clears 4.5:1 on both surfaces and
`ColorContrastTests` checks both.

What stays flat: `List` / `Form` sections. Rows share the system's clipped
section container, so a per-row stroke would be cut at every corner and a
section-level edge has no hook. They keep the solid card fill only.

## Screenshots without tapping

**Set the skin with `-piruSkin <id>`, not the app-group plist.** DEBUG builds
also take `-piruSkin hanabi` / `-piruScheme light|dark`, which wear a skin at
launch with ownership ignored. Writing the app group's `.plist` from
outside does **not** work on a booted simulator however carefully it is
sequenced: `cfprefsd` serves its own cached copy and flushes it back over the
edit, so the app still reads the old value — verified through an app restart, a
`cfprefsd` kickstart and a full device reboot, all of which still came up
`.piru`.

`pipeline/screenshots.py` shoots every screen in every skin the picker offers,
per language, into `Store/shots/<locale>/skins/<skin>/` — one command, no
tapping ("Screenshots" in the repo's AGENTS.md). For a single ad-hoc screen,
DEBUG builds accept `-piruRoute <piru://url>` as a launch argument and land on
that screen (after `SubstanceStore.ensureAllLoaded()`), because `simctl
openurl` is stopped by the untappable "Open in Piru?" sheet. Combine with
`AppNavigator.selectedTab` in the standard defaults and the app-group `skin`
key to screenshot any screen in any skin.

## Later

- Per-file section headers (eyebrows) are private today; a shared component
  would let the label face reach them.
- The remaining `.font(.system(size:))` sites are numbers, icons, and export
  renderers, which stay on the system face by design.
- Title sparkles: navigation titles are UIKit-drawn, so the site's ✦ stickers
  on the title have no SwiftUI hook yet.
- The next batch from the user's apps: Shrine, Mochi, Shizuka, Hoshi, Hanabi.
- kagerou.glass, the other developer's site, as a skin.

## A skin does not change the app icon

Since 2026-12-23 the icon comes in eight more colors, picked by hand in the wardrobe's menu
(`design-system/icons/recolor.py`): pill, seam, heart, face and ground are each turned in Oklch, which
is the re-tinting the paragraphs below found missing. The blush stays pink on all of them. An icon is
still its own choice and does not follow the skin.

Tried and parked (2026-09-22, `git stash` "skin-themed alternate app icons").
The mechanism works and is cheap — but the *result* does not, so the bar for
bringing it back is a design answer, not a build-setting one.

What was verified, end to end: a per-skin Icon Composer bundle dropped in
`Piru/AltIcons/<Name>.icon` is picked up by the synchronized group with no
pbxproj file reference; `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` in the
two app configs turns them into real `CFBundleAlternateIcons` entries; and
`setAlternateIconName` then binds to them. Six skins were rendered this way.

Why it was dropped: a skin's ground is dark and low-chroma on purpose, so
swapping only the icon's background gradient gave four skins (Tsuki, ely.pink,
Yuki, Kumo) that are the same dark square at Home Screen size. Only Jellyfish
(teal) and Hebi (violet-black) read apart. Making the set work means re-tinting
the pill, heart and face per skin — the mascot is the recognisable thing, and
it stayed pink in all six. That is icon design, not a palette derivation, and
`build_skin_palettes.py` cannot generate it.

Two things worth keeping whoever picks this up:

- **Preview icons with `actool`, not the simulator.** `xcrun actool <X>.icon
  --compile <dir> --app-icon <X> --target-device iphone --platform
  iphonesimulator …` emits a rendered `<X>60x60@2x.png` beside `Assets.car` —
  Apple's real Liquid Glass render, in about a second, with no build. The
  simulator is the wrong instrument here: `setAlternateIconName` returns
  success and `alternateIconName` reads back correctly while SpringBoard keeps
  drawing the old icon from its cache.
- **The icon follows a deliberate choice, never the skin.** iOS shows its "You
  have changed the icon" alert on every `setAlternateIconName`, so wiring the
  icon to `SkinStore.setSkin` fires an alert on each try-on settle. If it comes
  back, it is its own picker.
