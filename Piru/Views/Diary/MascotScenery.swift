import SwiftUI

/// What is behind Piru. Drawn in code, like everything else about them.
enum MascotScenery: String, CaseIterable, Identifiable {
    case plain
    case window
    case rain
    case stars
    case garden
    case library

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .plain: "Plain"
        case .window: "Window"
        case .rain: "Rainy Night"
        case .stars: "Stars"
        case .garden: "Garden"
        case .library: "Reading Room"
        }
    }

    /// Whether it comes only with Everything, Forever.
    var comesWithEverything: Bool {
        self != .plain && self != .window
    }

    /// Whether Piru stands on a dark ground there, at `hour`. `nil` leaves it to
    /// the color scheme.
    func isDark(hour _: Double) -> Bool? {
        switch self {
        case .plain: nil
        case .window, .garden: false
        case .rain, .stars, .library: true
        }
    }
    /// Deterministic scattered unit value in `[0, 1)`.
    nonisolated static func scatter(_ index: Int, _ salt: Int = 0) -> Double {
        let value = sin(Double(index) * 127.1 + Double(salt) * 311.7) * 43_758.5453
        return value - value.rounded(.down)
    }

    /// Twinkle opacity in `[0.45, 1]` for one star in `.stars` scenery, with
    /// per-star phase reduction so wall-clock timestamps stay continuous with
    /// no hourly wrap jump.
    nonisolated static func starGlow(star: Int, time: TimeInterval) -> Double {
        let rate = 0.5 + scatter(star, 3)
        let period = 2 * .pi / rate
        let phase = SceneRenderer.wrappedPhase(time: time, period: period, offset: Double(star))
        return 0.45 + 0.55 * (0.5 + 0.5 * sin(phase))
    }

    /// Normalized fall progress in `[0, 1)` for one drop in `.rain` scenery.
    nonisolated static func rainFall(drop: Int, time: TimeInterval) -> Double {
        let speed = 0.7 + 0.6 * scatter(drop, 4)
        return SceneRenderer.wrappedUnit(start: scatter(drop, 5), rate: speed, time: time)
    }
}

extension Outfit {
    /// The scenery, or the plain one while it comes with Everything, Forever and
    /// this person does not own it.
    @MainActor var background: MascotScenery {
        let chosen = MascotScenery(rawValue: scenery) ?? .plain
        return chosen.comesWithEverything && !PiruClub.hasEverything ? .plain : chosen
    }
}

struct MascotSceneryView: View {
    let scenery: MascotScenery
    /// A picture holds one moment; on screen the rain falls and the stars turn.
    var isStill = false
    var date = DebugClock.now

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static let frameInterval = 1.0 / 15

    private var hour: Double {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
    }

    private var moves: Bool {
        (scenery == .rain || scenery == .stars) && !isStill && !reduceMotion
    }

    var body: some View {
        if scenery == .plain {
            Color.clear
        } else if moves {
            TimelineView(.animation(minimumInterval: Self.frameInterval, paused: scenePhase == .background)) { timeline in
                canvas(at: timeline.date.timeIntervalSinceReferenceDate)
            }
        } else {
            canvas(at: 12)
        }
    }

    private func canvas(at time: Double) -> some View {
        Canvas { context, size in
            SceneryPainter(context: context, size: size, time: time, hour: hour).draw(scenery)
        }
        .accessibilityHidden(true)
    }
}

/// The pictures themselves. Sizes are shares of the canvas, so one drawing fills
/// a stage, a widget and a shared picture alike.
private struct SceneryPainter {
    var context: GraphicsContext
    let size: CGSize
    let time: Double
    let hour: Double

    private var w: CGFloat {
        size.width
    }

    private var h: CGFloat {
        size.height
    }

    func draw(_ scenery: MascotScenery) {
        switch scenery {
        case .plain: break
        case .window: window()
        case .rain: rain()
        case .stars: stars()
        case .garden: garden()
        case .library: library()
        }
    }

    // MARK: Pieces

    /// A color by lightness, chroma and hue, the way the app defines its own.
    private func ink(_ lightness: Double, _ chroma: Double, _ hue: Double, _ opacity: Double = 1) -> Color {
        let angle = hue * .pi / 180
        let a = chroma * cos(angle), b = chroma * sin(angle)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return Color(
            .sRGBLinear,
            red: min(max(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, 0), 1),
            green: min(max(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, 0), 1),
            blue: min(max(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s, 0), 1),
            opacity: opacity,
        )
    }

    private func fill(_ rect: CGRect, _ colors: [Color]) {
        context.fill(Path(rect), with: .linearGradient(
            Gradient(colors: colors), startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY),
        ))
    }

    /// The same scattered numbers every frame.
    private func scatter(_ index: Int, _ salt: Int = 0) -> Double {
        MascotScenery.scatter(index, salt)
    }

    private func hill(from left: CGFloat, over top: CGFloat, to right: CGFloat, in frame: CGRect, _ color: Color, into layer: GraphicsContext) {
        var path = Path()
        path.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * left))
        path.addQuadCurve(
            to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * right),
            control: CGPoint(x: frame.midX, y: frame.minY + frame.height * top),
        )
        path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
        path.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
        path.closeSubpath()
        layer.fill(path, with: .color(color))
    }

    /// The sky outside, by the clock: night, dawn, day, dusk.
    private var sky: [Color] {
        switch hour {
        case 5 ..< 8: [ink(0.83, 0.07, 280), ink(0.88, 0.08, 20), ink(0.93, 0.07, 70)]
        case 8 ..< 17: [ink(0.82, 0.08, 235), ink(0.92, 0.04, 220)]
        case 17 ..< 20: [ink(0.68, 0.10, 295), ink(0.80, 0.12, 10), ink(0.89, 0.10, 65)]
        default: [ink(0.27, 0.07, 280), ink(0.40, 0.09, 295)]
        }
    }

    private var isNight: Bool {
        hour < 5 || hour >= 20
    }

    private func floor(_ color: Color, _ line: Color, at height: CGFloat = 0.82) {
        context.fill(Path(CGRect(x: 0, y: h * height, width: w, height: h * (1 - height))), with: .color(color))
        context.fill(Path(CGRect(x: 0, y: h * height, width: w, height: max(1, h * 0.006))), with: .color(line))
    }

    private func pane(_ frame: CGRect, arched: Bool, _ inside: (GraphicsContext, CGRect) -> Void) {
        let shape = Path(roundedRect: frame, cornerRadii: RectangleCornerRadii(
            topLeading: arched ? frame.width / 2 : 8, bottomLeading: 6, bottomTrailing: 6, topTrailing: arched ? frame.width / 2 : 8,
        ))
        var layer = context
        layer.clip(to: shape)
        inside(layer, frame)
        let bar = max(3, w * 0.012)
        context.stroke(shape, with: .color(ink(0.99, 0.01, 60)), lineWidth: bar * 1.6)
        var bars = Path()
        bars.move(to: CGPoint(x: frame.midX, y: frame.minY))
        bars.addLine(to: CGPoint(x: frame.midX, y: frame.maxY))
        bars.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * 0.52))
        bars.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * 0.52))
        context.stroke(bars, with: .color(ink(0.99, 0.01, 60)), lineWidth: bar)
        context.fill(
            Path(roundedRect: CGRect(x: frame.minX - bar * 2, y: frame.maxY, width: frame.width + bar * 4, height: bar * 2.4), cornerRadius: bar),
            with: .color(ink(0.97, 0.015, 40)),
        )
    }

    // MARK: Scenes

    private func window() {
        fill(CGRect(origin: .zero, size: size), [ink(0.94, 0.035, 5), ink(0.96, 0.025, 20)])
        let width = min(w * 0.62, h * 0.72)
        pane(CGRect(x: w / 2 - width / 2, y: h * 0.07, width: width, height: h * 0.66), arched: true) { layer, frame in
            layer.fill(Path(frame), with: .linearGradient(
                Gradient(colors: sky), startPoint: CGPoint(x: frame.midX, y: frame.minY), endPoint: CGPoint(x: frame.midX, y: frame.maxY),
            ))
            let light = CGRect(x: frame.minX + frame.width * 0.68, y: frame.minY + frame.height * 0.2, width: frame.width * 0.16, height: frame.width * 0.16)
            layer.fill(Path(ellipseIn: light), with: .color(ink(0.97, 0.05, 95, 0.95)))
            if isNight {
                for star in 0 ..< 26 {
                    let point = CGPoint(x: frame.minX + frame.width * scatter(star), y: frame.minY + frame.height * 0.7 * scatter(star, 1))
                    let r = 0.8 + 1.4 * scatter(star, 2)
                    layer.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: r, height: r)), with: .color(.white.opacity(0.9)))
                }
            }
            let dim = isNight ? 0.34 : 0
            hill(from: 0.70, over: 0.52, to: 0.74, in: frame, ink(0.80 - dim, 0.07, 160), into: layer)
            hill(from: 0.86, over: 0.66, to: 0.80, in: frame, ink(0.72 - dim, 0.09, 150), into: layer)
        }
        curtain(leading: true, width: width)
        curtain(leading: false, width: width)
        floor(ink(0.86, 0.05, 40), ink(0.78, 0.06, 35))
    }

    private func curtain(leading: Bool, width: CGFloat) {
        let edge = leading ? w / 2 - width / 2 - w * 0.06 : w / 2 + width / 2 + w * 0.06
        let sign: CGFloat = leading ? 1 : -1
        for fold in 0 ..< 4 {
            let x = edge + sign * CGFloat(fold) * w * 0.032
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x + sign * w * 0.045, y: 0))
            path.addQuadCurve(to: CGPoint(x: x + sign * w * 0.02, y: h * 0.82), control: CGPoint(x: x + sign * w * 0.05, y: h * 0.42))
            path.addLine(to: CGPoint(x: x - sign * w * 0.02, y: h * 0.82))
            path.closeSubpath()
            context.fill(path, with: .color(ink(fold.isMultiple(of: 2) ? 0.86 : 0.82, 0.075, 0)))
        }
    }

    private func rain() {
        fill(CGRect(origin: .zero, size: size), [ink(0.30, 0.05, 290), ink(0.36, 0.055, 300)])
        let frame = CGRect(x: w * 0.08, y: h * 0.07, width: w * 0.84, height: h * 0.66)
        pane(frame, arched: false) { layer, frame in
            layer.fill(Path(frame), with: .linearGradient(
                Gradient(colors: [ink(0.22, 0.05, 270), ink(0.38, 0.07, 285)]),
                startPoint: CGPoint(x: frame.midX, y: frame.minY), endPoint: CGPoint(x: frame.midX, y: frame.maxY),
            ))
            for house in 0 ..< 9 {
                let width = frame.width / 8, height = frame.height * (0.22 + 0.36 * scatter(house))
                let block = CGRect(x: frame.minX + CGFloat(house) * width * 0.92, y: frame.maxY - height, width: width, height: height)
                layer.fill(Path(block), with: .color(ink(0.20 + 0.05 * scatter(house, 1), 0.04, 280)))
                for lamp in 0 ..< 10 where scatter(house * 13 + lamp, 2) > 0.45 {
                    let column = CGFloat(lamp % 2), row = CGFloat(lamp / 2)
                    let glass = CGRect(
                        x: block.minX + width * (0.22 + 0.34 * column), y: block.minY + 8 + row * height * 0.19, width: width * 0.18, height: height * 0.09,
                    )
                    layer.fill(Path(glass), with: .color(ink(0.86, 0.12, 80, 0.85)))
                }
            }
            for drop in 0 ..< 90 {
                let fall = MascotScenery.rainFall(drop: drop, time: time)
                let x = frame.minX + frame.width * scatter(drop, 6), y = frame.minY + frame.height * (fall * 1.1 - 0.05)
                var streak = Path()
                streak.move(to: CGPoint(x: x, y: y))
                streak.addLine(to: CGPoint(x: x - 1.5, y: y + h * 0.035))
                layer.stroke(streak, with: .color(.white.opacity(0.16 + 0.24 * scatter(drop, 7))), lineWidth: 1.2)
            }
        }
        floor(ink(0.27, 0.05, 310), ink(0.44, 0.07, 320))
    }

    private func stars() {
        fill(CGRect(origin: .zero, size: size), [ink(0.17, 0.06, 280), ink(0.27, 0.09, 295), ink(0.40, 0.10, 330)])
        for star in 0 ..< 110 {
            let glow = MascotScenery.starGlow(star: star, time: time)
            let r = 0.8 + 2.2 * pow(scatter(star, 2), 3)
            let point = CGPoint(x: w * scatter(star), y: h * 0.86 * scatter(star, 1))
            context.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: r, height: r)), with: .color(.white.opacity(glow)))
        }
        let moon = CGRect(x: w * 0.76, y: h * 0.08, width: h * 0.13, height: h * 0.13)
        var crescent = context
        crescent.clip(to: Path(ellipseIn: moon.offsetBy(dx: -moon.width * 0.34, dy: -moon.height * 0.12)), options: .inverse)
        crescent.fill(Path(ellipseIn: moon), with: .color(ink(0.95, 0.05, 95)))
        hill(from: 0.88, over: 0.78, to: 0.90, in: CGRect(origin: .zero, size: size), ink(0.24, 0.06, 300), into: context)
    }

    private func garden() {
        fill(CGRect(origin: .zero, size: size), [ink(0.86, 0.065, 230), ink(0.95, 0.03, 200)])
        for cloud in 0 ..< 3 {
            let x = w * (0.12 + 0.36 * CGFloat(cloud)), y = h * (0.12 + 0.09 * CGFloat(cloud % 2))
            for puff in 0 ..< 4 {
                let r = h * (0.05 + 0.025 * scatter(cloud * 5 + puff))
                context.fill(
                    Path(ellipseIn: CGRect(x: x + CGFloat(puff) * r * 0.9 - r, y: y - r * (puff == 1 || puff == 2 ? 1.2 : 0.8), width: r * 2, height: r * 1.7)),
                    with: .color(.white.opacity(0.85)),
                )
            }
        }
        let whole = CGRect(origin: .zero, size: size)
        hill(from: 0.66, over: 0.50, to: 0.62, in: whole, ink(0.84, 0.085, 145), into: context)
        hill(from: 0.76, over: 0.68, to: 0.78, in: whole, ink(0.78, 0.11, 140), into: context)
        for flower in 0 ..< 34 {
            let y = 0.78 + 0.2 * scatter(flower, 1), r = h * (0.008 + 0.014 * (y - 0.74) * 4)
            let middle = CGPoint(x: w * scatter(flower), y: h * y)
            let petals = [ink(0.98, 0.01, 20), ink(0.80, 0.13, 5), ink(0.78, 0.10, 305), ink(0.90, 0.11, 90)][flower % 4]
            for petal in 0 ..< 5 {
                let angle = Double(petal) / 5 * 2 * .pi
                context.fill(
                    Path(ellipseIn: CGRect(x: middle.x + cos(angle) * r - r * 0.62, y: middle.y + sin(angle) * r - r * 0.62, width: r * 1.24, height: r * 1.24)),
                    with: .color(petals),
                )
            }
            context.fill(Path(ellipseIn: CGRect(x: middle.x - r * 0.45, y: middle.y - r * 0.45, width: r * 0.9, height: r * 0.9)), with: .color(ink(0.86, 0.15, 85)))
        }
    }

    private func library() {
        fill(CGRect(origin: .zero, size: size), [ink(0.29, 0.045, 35), ink(0.35, 0.055, 40)])
        let rows = 4, top = h * 0.05, height = h * 0.185
        for row in 0 ..< rows {
            let base = top + CGFloat(row + 1) * height
            var x = w * 0.03, book = row * 40
            while x < w * 0.97 {
                let width = w * (0.018 + 0.022 * scatter(book)), tall = height * (0.55 + 0.3 * scatter(book, 1))
                if scatter(book, 2) > 0.1 {
                    let hue = [5.0, 35, 80, 160, 250, 300, 340][Int(scatter(book, 3) * 6.99)]
                    let spine = CGRect(x: x, y: base - tall, width: width - 1.5, height: tall)
                    context.fill(Path(roundedRect: spine, cornerRadius: 1.5), with: .color(ink(0.47 + 0.13 * scatter(book, 4), 0.07, hue)))
                    context.fill(Path(CGRect(x: spine.minX, y: spine.minY + tall * 0.18, width: spine.width, height: 1.5)), with: .color(ink(0.84, 0.08, 85, 0.7)))
                }
                x += width
                book += 1
            }
            context.fill(Path(CGRect(x: 0, y: base, width: w, height: h * 0.018)), with: .color(ink(0.43, 0.06, 45)))
        }
        // The lamp's light, warm over everything near it.
        let lamp = CGPoint(x: w * 0.5, y: h * 0.42)
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [ink(0.88, 0.11, 75, 0.42), ink(0.6, 0.1, 60, 0)]), center: lamp, startRadius: 0, endRadius: max(w, h) * 0.6,
        ))
        floor(ink(0.38, 0.06, 35), ink(0.52, 0.07, 45))
    }
}

/// Piru with whatever is behind them.
struct MascotStage: View {
    let outfit: Outfit
    var mood: MascotMood = .calm
    var pleased = 0
    var atDesk = false

    var body: some View {
        let scenery = outfit.background
        MascotView(outfit: outfit, mood: mood, pleased: pleased, atDesk: atDesk, onDark: scenery.isDark(hour: 12))
            .background { MascotSceneryView(scenery: scenery) }
    }
}
