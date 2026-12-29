import SwiftUI

extension View {
    /// The skin's ground behind a screen: the background color, and — for a
    /// decorated skin with decorations on — the scene over it. Replaces
    /// `.background(Theme.background)` at every screen root; graph code that
    /// *fills* with `Theme.background` (dot rings, fades) keeps the plain color.
    /// Screen roots only: a component that paints this multiplies the layer.
    func skinBackdrop() -> some View {
        background { SkinBackdrop().ignoresSafeArea() }
    }
}

/// The decoration layer. One `Canvas` on one `TimelineView` clock draws the
/// skin's scene (stickers over a dotted ground, a night sky, or deep water)
/// and the glyph stickers on top of it — every screen root gets exactly one
/// of these, so the cost is one draw pass per frame however many stickers,
/// stars or jellyfish it holds. Everything is a pure function of `(size,
/// time)` from a seeded RNG, so a screen looks the same every time it appears
/// and nothing needs a history buffer. Motion stops under Reduce Motion, and
/// the whole layer is a plain color when the toggle is off.
///
/// Drawing lessons carried over from rocuronium's jellyfish: no `.blur` or
/// `.shadow` filters in the hot path — a glow is a radial gradient that
/// reaches zero alpha at its own edge — and glows over dark water composite
/// additively, or a color only reads as paler, not as emitting.
struct SkinBackdrop: View {
    /// The skin to draw. `nil` follows the one the app is wearing; a preview
    /// card names its own, and always shows that skin's decorations.
    var skin: Skin?
    /// `false` holds the scene on one still frame, for the preview cards that
    /// are not the one in front.
    var animates = true

    @State private var skins = SkinStore.shared
    /// The screen this backs is on screen. Every tab root and every pushed
    /// screen keeps its backdrop alive; only the visible one may tick.
    @State private var visible = false
    /// This backdrop took a hold on ``SkinMotion`` and owes it a release.
    @State private var holdsMotion = false
    @State private var power = SkinPower.shared
    @State private var cabinet = ArcadeCabinet.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    /// True on a pushed screen or a sheet, false on a tab root.
    @Environment(\.isPresented) private var isPresented
    /// Latches `isPresented`: it turns false the moment a pop or a dismiss
    /// begins, and the screen sliding away must keep its glass until it is gone.
    @State private var wasPresented = false

    var body: some View {
        let skin = skin ?? skins.current
        ZStack {
            skin.background
            if let decor = skin.decorations, self.skin != nil || skins.decorationsEnabled {
                if case .stickers = decor.scene {
                    stickerGlow(skin)
                }
                // Resolved outside the canvas: reads inside the renderer
                // closure are not tracked by Observation.
                let dark = colorScheme == .dark
                // A preview card names its skin and always shows the root scene.
                let presented = self.skin == nil && (isPresented || wasPresented)
                // `visible` says this screen is on top of its stack; the scene
                // phase says the app is on screen at all, so the clock stops
                // the moment the app is backgrounded rather than whenever the
                // timeline notices. It does not catch a macOS scene that state
                // restoration rebuilt without a window: that scene reports
                // `.active` and its canvas ticks like a visible one.
                // And holds still under the arcade cabinet, which covers it: the
                // round is the only scene worth a frame while it plays.
                let animate = animates && !decor.scene.isStill && !reduceMotion && visible && scenePhase != .background && !power.isThermallyConstrained && !cabinet.isPlaying
                // The Kaleidoscope's rate goes by how it is being drawn.
                let sceneRate = if case .kaleidoscope = decor.scene { KaleidoscopeTint.shared.scene.frameRate } else { decor.scene.frameRate }
                let interval = Self.frameInterval(rate: Self.measuredRate ?? sceneRate, lowPower: power.isLowPower)
                let atlas = GlyphAtlas.images(for: skin, decor: decor, dark: dark, scale: displayScale)
                let wheel = WheelAtlas.images(for: decor.scene, dark: dark, scale: displayScale)
                let garden = GardenAtlas.images(for: decor.scene, dark: dark, scale: displayScale)
                let textures = SkinTextures.tiles(for: decor.scene, dark: dark, scale: displayScale)
                // Only the app's own backdrop plays the round: a preview card has
                // its own size, and the idle round is laid out for the window.
                let playsRound = self.skin == nil && decor.scene.isArcade
                // Stays in the screen's own graph. Hosting the canvas in its
                // own hosting controller was measured: the display link still
                // reached the screen's `ForEach` evictors once per tick, and
                // the hosting view added a layout pass per tick on top — more
                // work, not less, on both platforms.
                TimelineView(.animation(minimumInterval: interval, paused: !animate)) { timeline in
                    let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    // Polled, not observed — see `SkinMotion.tilt`.
                    let tilt = reduceMotion ? .zero : SkinMotion.shared.tilt
                    // The wall clock, for a sky that follows the day.
                    let clock = SceneClock(date: timeline.date)
                    let round = playsRound ? cabinet.idleScene(at: timeline.date.timeIntervalSinceReferenceDate) : nil
                    // `@Sendable`: a closure formed in this main-actor body
                    // would otherwise inherit main-actor isolation, and the
                    // asynchronous renderer calls it off the main thread on
                    // hardware. Everything it captures is a `Sendable` value.
                    Canvas(rendersAsynchronously: true) { @Sendable context, size in
                        SceneRenderer(decor: decor, atlas: atlas, wheel: wheel, garden: garden, textures: textures, size: size, time: t, dark: dark, tilt: tilt, clock: clock, presented: presented, arcadeRound: round).draw(in: &context)
                    }
                    // A shader scene lives here, inside the timeline: it takes
                    // this clock, so `SkinPower` and Reduce Motion govern its
                    // frames exactly as they govern the canvas's.
                    .background {
                        if case .kaleidoscope = decor.scene {
                            let tint = KaleidoscopeTint.shared
                            // `t` is zero under Reduce Motion: the scene's own
                            // first frame, whatever its clock has been set to.
                            let motion = KaleidoscopeMotion(time: t == 0 ? 0 : tint.settings.clock(at: t), wallTime: t, scene: tint.scene)
                            KaleidoscopeField(scene: tint.scene, motion: motion, dark: dark, ground: skin.background, presented: presented)
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear {
                    visible = true
                    if animates, decor.scene.followsTilt, !reduceMotion {
                        SkinMotion.shared.retain()
                        holdsMotion = true
                    }
                }
                .onDisappear {
                    visible = false
                    if holdsMotion {
                        SkinMotion.shared.release()
                        holdsMotion = false
                    }
                }
                if presented, decor.scene.veilsDepth {
                    StainedGlass(tint: skin.background, lead: skin.palette.stroke)
                }
            }
        }
        .onChange(of: isPresented, initial: true) { _, presented in
            if presented { wasPresented = true }
        }
    }

    /// `-piruBackdropRate <frames a second>` runs every scene at that rate
    /// for this launch of a DEBUG build, to measure what a rate costs.
    private static let measuredRate: Double? = {
        #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-piruBackdropRate"), args.indices.contains(i + 1), let rate = Double(args[i + 1]), rate >= 1, rate <= 120 {
                return rate
            }
        #endif
        return nil
    }()

    /// Seconds between frames, from the scene's own ``SkinScene/frameRate``.
    /// Low Power Mode halves it: every frame is a full SwiftUI transaction
    /// and a Core Animation commit, so the frame count, more than the drawing
    /// in it, is what the battery pays for.
    nonisolated static func frameInterval(rate: Double, lowPower: Bool) -> Double {
        let base = 1 / rate
        return lowPower ? base * 2 : base
    }

    /// The site's `radial-gradient(115% 70% at 50% -6%, pink 0.12)`.
    private func stickerGlow(_ skin: Skin) -> some View {
        RadialGradient(
            colors: [skin.accentMark.opacity(0.14), .clear],
            center: UnitPoint(x: 0.5, y: -0.06),
            startRadius: 0,
            endRadius: 520,
        )
    }
}

// MARK: - Pieces

/// The glyph stickers as bitmaps: every glyph of a skin at every size bucket,
/// rendered once per skin and appearance and kept. Text layout is the
/// expensive part of a sticker; at 20 fps across every live backdrop it was
/// enough to hang the phone. A bitmap blit is not.
private enum GlyphAtlas {
    private static var cache: [String: [Image]] = [:]

    @MainActor
    static func images(for skin: Skin, decor: SkinDecorations, dark: Bool, scale: CGFloat) -> [Image] {
        let key = "\(skin.rawValue)|\(dark)|\(scale)"
        if let cached = cache[key] { return cached }
        var images: [Image] = []
        for glyph in decor.glyphs {
            for size in SceneRenderer.glyphSizes {
                let renderer = ImageRenderer(
                    content: Text(verbatim: glyph.symbol)
                        .font(.system(size: size))
                        .foregroundStyle(glyph.color)
                        .padding(4)
                        .environment(\.colorScheme, dark ? .dark : .light),
                )
                renderer.scale = scale
                renderer.isOpaque = false
                if let cg = renderer.cgImage {
                    images.append(Image(decorative: cg, scale: scale))
                } else {
                    images.append(Image(systemName: "circle.fill"))
                }
            }
        }
        cache[key] = images
        return images
    }
}

/// Glyph's garden, baked: each piece of `GlyphGarden.sources` as a picture,
/// twice (the theme's two frames, which trade places to make the digits
/// flicker), in that order. Baked on the main actor like ``GlyphAtlas``,
/// because `Text` cannot cross into the nonisolated renderer, and once,
/// because a plant is a few hundred characters and its glow is a blur: far
/// too much to set every frame, and nothing to move as a finished picture.
enum GardenAtlas {
    private static var cache: [String: [Image]] = [:]

    @MainActor
    static func images(for scene: SkinScene, dark: Bool, scale: CGFloat) -> [Image] {
        guard case let .glyphGarden(tokens) = scene else { return [] }
        let key = "\(dark)|\(scale)"
        if let cached = cache[key] { return cached }
        var images: [Image] = []
        for source in GlyphGarden.sources {
            let cells = GlyphGarden.cells(of: source)
            let size = GlyphGarden.pictureSize(of: source)
            for second in [false, true] {
                let renderer = ImageRenderer(
                    content: GardenPicture(cells: cells, second: second, inks: tokens.inks, glows: dark)
                        .frame(width: size.width, height: size.height)
                        .environment(\.colorScheme, dark ? .dark : .light),
                )
                renderer.scale = scale
                renderer.isOpaque = false
                if let cg = renderer.cgImage {
                    images.append(Image(decorative: cg, scale: scale))
                } else {
                    images.append(Image(systemName: "circle.fill"))
                }
            }
        }
        cache[key] = images
        return images
    }
}

/// One piece of the garden, printed the way the theme prints its SVG: every
/// cell a character in its ink at its level, over two blurred copies of the
/// same for the glow. By day dark ink does not shine, and thin type on pale
/// paper is a line drawing with nothing in it: there each cell is first laid
/// down as a stain of its ink, run soft, so a petal is a wash of its color
/// with the digits printed over it.
private struct GardenPicture: View {
    let cells: [GlyphGarden.Cell]
    let second: Bool
    let inks: [Color]
    let glows: Bool

    var body: some View {
        Canvas { context, _ in
            var set: [String: GraphicsContext.ResolvedText] = [:]
            func print(into layer: inout GraphicsContext, strength: Double) {
                for cell in cells {
                    let glyph = second ? cell.second : cell.glyph
                    let key = "\(glyph)\(cell.ink)"
                    let text: GraphicsContext.ResolvedText
                    if let known = set[key] {
                        text = known
                    } else {
                        let ink = inks.indices.contains(cell.ink) ? inks[cell.ink] : Color.white
                        text = layer.resolve(Text(String(glyph)).font(.system(size: 5.9, weight: glows ? .medium : .bold, design: .monospaced)).foregroundStyle(ink))
                        set[key] = text
                    }
                    // By day the faint levels would be lost on the paper:
                    // they start from a third.
                    let level = Double(cell.level) / 5
                    layer.opacity = (glows ? level : 0.34 + 0.66 * level) * strength
                    layer.draw(text, at: CGPoint(
                        x: GlyphGarden.margin + (Double(cell.column) + 0.5) * GlyphGarden.cellWidth,
                        y: GlyphGarden.margin + (Double(cell.row) + 0.5) * GlyphGarden.cellHeight,
                    ), anchor: .center)
                }
            }
            if !glows {
                context.drawLayer { stain in
                    stain.addFilter(.blur(radius: 2.6))
                    for cell in cells {
                        let ink = inks.indices.contains(cell.ink) ? inks[cell.ink] : Color.white
                        stain.fill(
                            Path(CGRect(
                                x: GlyphGarden.margin + Double(cell.column) * GlyphGarden.cellWidth,
                                y: GlyphGarden.margin + Double(cell.row) * GlyphGarden.cellHeight,
                                width: GlyphGarden.cellWidth, height: GlyphGarden.cellHeight,
                            )),
                            with: .color(ink.opacity(0.14 + 0.24 * Double(cell.level) / 5)),
                        )
                    }
                }
            }
            if glows {
                context.drawLayer { halo in
                    halo.addFilter(.blur(radius: 5))
                    print(into: &halo, strength: 0.55)
                }
                context.drawLayer { halo in
                    halo.addFilter(.blur(radius: 1.8))
                    print(into: &halo, strength: 0.8)
                }
            }
            print(into: &context, strength: 1)
        }
    }
}

/// Where each run starts in ``WheelAtlas``'s flat array. The renderer is
/// nonisolated and cannot ask the atlas, so the layout is stated once here and
/// read from both sides.
nonisolated enum WheelAtlasIndex {
    static let planets = 12
}

/// The twelve zodiac signs and the seven classical planets, rendered once per
/// appearance the same way ``GlyphAtlas`` renders stickers: `Text` cannot cross
/// into the nonisolated renderer, so the type is baked to images on the main
/// actor first and blitted from there.
private enum WheelAtlas {
    /// Aries through Pisces, then Sun, Moon, Mercury, Venus, Mars, Jupiter,
    /// Saturn — the seven a chart drawn before 1781 would carry.
    ///
    /// Every one carries U+FE0E, the **text** presentation selector. Without
    /// it the zodiac codepoints default to emoji on iOS and render as filled
    /// purple tiles: the wheel came back with twelve stickers on it instead of
    /// twelve engraved signs.
    private static let text = "\u{FE0E}"
    static let signs = ["♈", "♉", "♊", "♋", "♌", "♍", "♎", "♏", "♐", "♑", "♒", "♓"].map { $0 + text }
    static let planets = ["☉", "☽", "☿", "♀", "♂", "♃", "♄"].map { $0 + text }

    private static var cache: [String: [Image]] = [:]

    @MainActor
    static func images(for scene: SkinScene, dark: Bool, scale: CGFloat) -> [Image] {
        guard case let .ephemeris(e) = scene else { return [] }
        let key = "ephemeris|\(dark)|\(scale)"
        if let cached = cache[key] { return cached }
        var images: [Image] = []
        for (symbol, size) in signs.map({ ($0, 15.0) }) + planets.map({ ($0, 17.0) }) {
            let renderer = ImageRenderer(
                content: Text(verbatim: symbol)
                    .font(.system(size: size, design: .serif))
                    .foregroundStyle(e.ink)
                    .padding(3)
                    .environment(\.colorScheme, dark ? .dark : .light),
            )
            renderer.scale = scale
            renderer.isOpaque = false
            if let cg = renderer.cgImage {
                images.append(Image(decorative: cg, scale: scale))
            } else {
                images.append(Image(systemName: "circle"))
            }
        }
        cache[key] = images
        return images
    }
}
