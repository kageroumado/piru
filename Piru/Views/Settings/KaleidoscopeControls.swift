import SwiftUI

// The Kaleidoscope's own controls, as rows of the skins list under the
// carousel and its button. Everything here is drawn in the scene's light: the
// beads, the rails and the mirrors' diagrams take the colors the picture has
// now, so the controls change as they change it.

// MARK: - Colors

/// The colors: left to travel, or chosen. Travelling, the row shows an orb
/// that runs through the colors the skin travels, which says what the setting
/// does without a line of copy under it. Chosen, it shows the wheel to turn, a hex code to
/// type and beads to tap.
///
/// Turning the wheel moves only the wheel. The app's colors follow when the
/// finger lifts: each new hue rebuilds the palette and redraws every screen,
/// which once a pick is nothing and once a point of a drag is a stutter.
struct KaleidoscopeColorRows: View {
    @State private var tint = KaleidoscopeTint.shared
    /// The hue under the finger while the wheel is being turned.
    @State private var turning: Double?
    @State private var hex = ""
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// The beads' hues: the skin's own violet first, then on round the wheel.
    private static let presets: [Double] = [280, 325, 355, 25, 60, 150, 195, 240]

    var body: some View {
        let shown = turning ?? tint.settings.fixedHue ?? tint.hue
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                modeTile(travelling: true, image: "arrow.triangle.2.circlepath") { Text("Shifting Colors") }
                modeTile(travelling: false, image: "paintpalette.fill") { Text("Custom Colors") }
            }
            if travels {
                KaleidoscopeOrb()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.sm)
            } else {
                picker(shown: shown, dark: colorScheme == .dark)
            }
        }
        .padding(.vertical, Spacing.xs)
        .onChange(of: shown, initial: true) { _, hue in
            if !typing { hex = KaleidoscopeHex.code(forHue: hue) }
        }
        .accessibilityElement(children: .contain)
    }

    private func modeTile(travelling: Bool, image: String, @ViewBuilder name: () -> Text) -> some View {
        let selected = travels == travelling
        return Button {
            guard !selected else { return }
            tint.setFixedHue(travelling ? nil : tint.hue)
        } label: {
            VStack(spacing: Spacing.xs) {
                Image(systemName: image)
                name()
                    .font(.piruLabel(.subheadline, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? Skin.kaleidoscope.onAccent : Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous)
                    .fill(selected ? Theme.accent : Theme.inputBackground)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func picker(shown: Double, dark: Bool) -> some View {
        HStack(alignment: .center, spacing: Spacing.lg) {
            KaleidoscopeHueWheel(hue: shown, dark: dark) { hue in
                turning = hue
            } commit: { hue in
                turning = nil
                tint.setFixedHue(hue)
            }
            .frame(width: Metrics.wheel, height: Metrics.wheel)

            VStack(alignment: .leading, spacing: Spacing.md) {
                hexField
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(0 ..< 2, id: \.self) { row in
                        HStack(spacing: Spacing.sm) {
                            ForEach(Self.presets[row * 4 ..< row * 4 + 4], id: \.self) { hue in
                                Button {
                                    tint.setFixedHue(hue)
                                } label: {
                                    KaleidoscopeBead(hue: hue, dark: dark)
                                        .frame(width: Metrics.bead, height: Metrics.bead)
                                        .padding(Metrics.ringGap)
                                        .overlay {
                                            Circle().strokeBorder(Theme.accent, lineWidth: 2).opacity(isHeld(at: hue) ? 1 : 0)
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hexField: some View {
        HStack(spacing: Spacing.xxs) {
            Text(verbatim: "#")
                .foregroundStyle(Theme.secondaryLabel)
            TextField(text: $hex) { Text(verbatim: "B45CFF") }
                .focused($typing)
                .neverAutocapitalize()
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(takeHex)
                .accessibilityLabel(Text("Hex Color"))
        }
        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
        .padding(.horizontal, Spacing.md)
        .frame(height: Metrics.field)
        .background {
            Capsule().fill(Theme.inputBackground)
        }
        .onChange(of: typing) { _, focused in
            if !focused { takeHex() }
        }
    }

    /// A code that names a color sets the colors to its hue. Anything else
    /// is put back to what the colors are.
    private func takeHex() {
        if let hue = KaleidoscopeHex.hue(ofCode: hex) {
            tint.setFixedHue(hue.rounded())
        }
        hex = KaleidoscopeHex.code(forHue: tint.settings.fixedHue ?? tint.hue)
    }

    private var travels: Bool {
        tint.settings.fixedHue == nil
    }

    private func isHeld(at hue: Double) -> Bool {
        guard turning == nil, let fixed = tint.settings.fixedHue else { return false }
        return abs((fixed - hue + 540).truncatingRemainder(dividingBy: 360) - 180) < 6
    }

    private enum Metrics {
        static let wheel = 148.0
        static let bead = 24.0
        static let ringGap = 4.0
        static let field = 34.0
    }
}

/// The travelling colors, shown as what they do: an orb that goes through the
/// skin's own round (``KaleidoscopeMotion/hue(round:)``), green left out as
/// the skin leaves it out. It laps in seconds where the skin takes most of an
/// hour, because a change too slow to see says nothing. Under Reduce Motion it holds every
/// color at once.
private struct KaleidoscopeOrb: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Metrics {
        static let size = 84.0
        /// Seconds for the orb to go out through the colors and back.
        static let lap = 14.0
        static let rate = 1.0 / 30
        static let stops = 12
    }

    var body: some View {
        Group {
            if reduceMotion {
                orb(fill: AnyShapeStyle(AngularGradient(colors: Self.wheel, center: .center)), glow: Self.wheel[0])
            } else {
                TimelineView(.animation(minimumInterval: Metrics.rate)) { context in
                    let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Metrics.lap) / Metrics.lap
                    let hue = KaleidoscopeMotion.hue(round: turn)
                    let color = KaleidoscopeLight.color(hue: hue, dark: true).displayP3.color
                    let far = KaleidoscopeLight.color(hue: hue + 50, dark: true).displayP3.color
                    orb(fill: AnyShapeStyle(LinearGradient(colors: [color, far], startPoint: .topLeading, endPoint: .bottomTrailing)), glow: color)
                }
            }
        }
        .frame(width: Metrics.size, height: Metrics.size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Shifting Colors"))
    }

    private func orb(fill: AnyShapeStyle, glow: Color) -> some View {
        Circle()
            .fill(fill)
            .overlay {
                // Lit from above, softly: a sphere, without a hard hot spot.
                Circle().fill(RadialGradient(colors: [.white.opacity(0.45), .white.opacity(0)], center: UnitPoint(x: 0.36, y: 0.28), startRadius: 0, endRadius: Metrics.size * 0.55))
            }
            .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1) }
            .shadow(color: glow.opacity(0.55), radius: 14)
    }

    private static let wheel: [Color] = (0 ... Metrics.stops).map {
        KaleidoscopeLight.color(hue: KaleidoscopeMotion.hue(round: Double($0) / Double(Metrics.stops)), dark: true).displayP3.color
    }
}

/// The knob of the skin's own controls, on a slider's rail and on the hue
/// wheel's ring: white, with a pip of the color it stands at, lifted a little
/// while it is held.
private struct KaleidoscopeKnob: View {
    let color: Color
    var held = false

    static let size = 26.0
    private static let pip = 9.0

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [.white, Color(white: 0.92)], startPoint: .top, endPoint: .bottom))
            .overlay { Circle().strokeBorder(.black.opacity(Theme.Opacity.hairline), lineWidth: 0.5) }
            .overlay {
                Circle()
                    .fill(color)
                    .frame(width: Self.pip, height: Self.pip)
            }
            .shadow(color: .black.opacity(0.3), radius: held ? 6 : 3, y: held ? 3 : 1.5)
            .frame(width: Self.size, height: Self.size)
            .scaleEffect(held ? 1.15 : 1)
            .animation(.snappy(duration: 0.18), value: held)
    }
}

/// A hex code and the hue it names. The skin takes a color's hue and gives
/// it the lightness the scene's light has there, so the code shown for a hue
/// is the light's own color and not the one that was typed.
nonisolated enum KaleidoscopeHex {
    /// The hue of `code`, six hex digits with or without `#`. `nil` when it
    /// is not a color, or is a gray, which has no hue to take.
    static func hue(ofCode code: String) -> Double? {
        let digits = code.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "#" }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        func linear(_ byte: UInt32) -> Double {
            let encoded = Double(byte) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        let color = Oklch(linearRed: linear(value >> 16 & 0xFF), green: linear(value >> 8 & 0xFF), blue: linear(value & 0xFF))
        return color.c < 0.02 ? nil : color.h
    }

    /// The scene's light at `hue`, as six hex digits of sRGB.
    static func code(forHue hue: Double) -> String {
        let rgb = KaleidoscopeLight.color(hue: hue, dark: true).linearRGB
        func byte(_ linear: Double) -> Int {
            let encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
            return Int((min(max(encoded, 0), 1) * 255).rounded())
        }
        return String(format: "%02X%02X%02X", byte(rgb.red), byte(rgb.green), byte(rgb.blue))
    }
}

/// One bead of the scene's light: a pale hot core in a halo of its hue, as
/// the far points of the picture are drawn.
private struct KaleidoscopeBead: View {
    let hue: Double
    let dark: Bool

    var body: some View {
        GeometryReader { proxy in
            let color = KaleidoscopeLight.color(hue: hue, dark: true).displayP3.color
            let edge = KaleidoscopeLight.color(hue: hue + 30, dark: true).displayP3.color
            Circle()
                .fill(RadialGradient(colors: [.white, color, edge], center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: proxy.size.width * 0.58))
                .shadow(color: color.opacity(dark ? 0.7 : 0.45), radius: proxy.size.width * 0.18)
        }
    }
}

/// The hue wheel: a ring in the colors the scene's light has at each hue, a
/// bead on it where the colors are, and that color's own bead in the middle.
/// Dragging round the ring reports each hue to `turn` and the last to
/// `commit`.
private struct KaleidoscopeHueWheel: View {
    let hue: Double
    let dark: Bool
    let turn: (Double) -> Void
    let commit: (Double) -> Void

    @GestureState private var held = false

    private enum Metrics {
        static let band = 22.0
        static let thumb = KaleidoscopeKnob.size
        static let stops = 24
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let track = (side - Metrics.thumb) / 2
            let angle = hue * .pi / 180
            ZStack {
                Circle()
                    .strokeBorder(AngularGradient(colors: Self.wheel, center: .center), lineWidth: Metrics.band)
                    .padding((Metrics.thumb - Metrics.band) / 2)
                    .overlay {
                        // A sheen, so the ring is glass and not paint.
                        Circle()
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0), .black.opacity(0.15)], startPoint: .top, endPoint: .bottom), lineWidth: Metrics.band)
                            .padding((Metrics.thumb - Metrics.band) / 2)
                    }
                KaleidoscopeBead(hue: hue, dark: dark)
                    .frame(width: side * 0.4, height: side * 0.4)
                KaleidoscopeKnob(color: KaleidoscopeLight.color(hue: hue, dark: true).displayP3.color, held: held)
                    .position(x: center.x + cos(angle) * track, y: center.y + sin(angle) * track)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { drag in
                        // Whole degrees, and none from the very middle, where
                        // a hair's movement is half the wheel.
                        guard let picked = Self.hue(at: drag.location, center: center, least: side * 0.12) else { return }
                        turn(picked)
                    }
                    .onEnded { drag in
                        commit(Self.hue(at: drag.location, center: center, least: 0) ?? hue)
                    },
            )
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { hue }, set: { commit($0) }), in: 0 ... 359, step: 1) { Text("Color") }
        }
    }

    /// The hue a point on the wheel stands for: the angle from its center,
    /// clockwise from three o'clock, as the ring is painted.
    private static func hue(at point: CGPoint, center: CGPoint, least: CGFloat) -> Double? {
        let dx = point.x - center.x, dy = point.y - center.y
        guard dx * dx + dy * dy >= least * least, dx != 0 || dy != 0 else { return nil }
        let degrees = atan2(dy, dx) * 180 / .pi
        return (degrees < 0 ? degrees + 360 : degrees).rounded(.down).truncatingRemainder(dividingBy: 360)
    }

    private static let wheel: [Color] = (0 ... Metrics.stops).map {
        KaleidoscopeLight.color(hue: Double($0) * 360 / Double(Metrics.stops), dark: true).displayP3.color
    }
}

// MARK: - Pattern

/// The pattern: the word it grows from, its mirrors, and how it is seen.
struct KaleidoscopePatternRows: View {
    @State private var tint = KaleidoscopeTint.shared
    /// The field's own text: the stored seed is only what it was last set to.
    @State private var seed = KaleidoscopeTint.shared.settings.seed
    @Environment(\.colorScheme) private var colorScheme

    /// Words the dice offers. Each grows a fold that lights its share of the
    /// screen without being turned up, by `KaleidoscopeFlight.plan`.
    private static let seedHeight = 44.0

    private static let offered = ["moth", "nova", "pixie", "sorbet", "melon", "ripple", "lantern", "syrup", "mango", "lemon", "prism", "petal", "plum"]

    var body: some View {
        engineRow
        seedRow
        mirrorsRow
        if tint.settings.engine != .fractal {
            KaleidoscopeSlider(title: "Detail", lowImage: "square", highImage: "square.grid.3x3", value: detail, range: 0 ... 1, hue: tint.hue + 10)
            KaleidoscopeSlider(title: "Line", lowImage: "pencil.line", highImage: "paintbrush.pointed.fill", value: line, range: 0 ... 1, hue: tint.hue + 30)
        }
        KaleidoscopeSlider(title: "Zoom", lowImage: "minus.magnifyingglass", highImage: "plus.magnifyingglass", value: zoom, range: 0 ... 1, hue: tint.hue)
        KaleidoscopeSlider(title: "Speed", lowImage: "tortoise.fill", highImage: "hare.fill", value: speed, range: KaleidoscopeSettings.speedRange, hue: tint.hue + 20)
        KaleidoscopeSlider(title: "Melt", lowImage: "drop", highImage: "drop.fill", value: melt, range: 0 ... 1, hue: tint.hue + 40)
        KaleidoscopeSlider(title: "Blur", lowImage: "aqi.low", highImage: "aqi.high", value: blur, range: 0 ... 1, hue: tint.hue + 50)
        Button {
            tint.resetPattern()
            seed = KaleidoscopePattern.defaultSeed
        } label: {
            Label("Reset Pattern", systemImage: "arrow.counterclockwise")
                .font(.piruLabel(.subheadline, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(tint.patternIsChanged ? Theme.accent : Theme.secondaryLabel)
        .disabled(!tint.patternIsChanged)
    }

    /// The two engines, side by side.
    private var engineRow: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(KaleidoscopeEngine.allCases, id: \.self) { engine in
                let selected = tint.settings.engine == engine
                Button {
                    tint.setEngine(engine)
                } label: {
                    VStack(spacing: Spacing.xs) {
                        Image(systemName: Self.image(for: engine))
                        Self.name(of: engine)
                            .font(.piruLabel(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selected ? Skin.kaleidoscope.onAccent : Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.md)
                    .background {
                        RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous)
                            .fill(selected ? Theme.accent : Theme.inputBackground)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private static func image(for engine: KaleidoscopeEngine) -> String {
        switch engine {
        case .fractal: "sparkles"
        case .halls: "building.columns"
        }
    }

    private static func name(of engine: KaleidoscopeEngine) -> Text {
        switch engine {
        case .fractal: Text("Fractal")
        case .halls: Text("Halls")
        }
    }

    /// The seed, named and drawn as a field: a word to type over, with what
    /// a word does written under it, and the dice beside it for another.
    private var seedRow: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Seed")
                .font(.piruLabel(.subheadline, weight: .semibold))
            HStack(spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "leaf.fill")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    TextField(KaleidoscopePattern.defaultSeed, text: $seed)
                        .font(.piruLabel(.body, weight: .semibold))
                        .neverAutocapitalize()
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .accessibilityLabel(Text("Seed"))
                }
                .padding(.horizontal, Spacing.md)
                .frame(height: Self.seedHeight)
                .background {
                    RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous).fill(Theme.inputBackground)
                }
                Button {
                    seed = Self.offered.filter { $0 != seed }.randomElement() ?? KaleidoscopePattern.defaultSeed
                } label: {
                    Image(systemName: "dice.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                        .frame(width: Self.seedHeight, height: Self.seedHeight)
                        .background {
                            RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous).fill(Theme.inputBackground)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Random Seed"))
            }
            Text("Any word generates its own pattern, and the same word always generates the same one.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .padding(.vertical, Spacing.xs)
        // Letter by letter, so the pattern grows as the word is typed. An
        // empty field is the skin's own word.
        .onChange(of: seed) { _, typed in
            let word = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            tint.setSeed(word.isEmpty ? KaleidoscopePattern.defaultSeed : word)
        }
    }

    private var mirrorsRow: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Mirrors")
                .font(.piruLabel(.subheadline, weight: .semibold))
            HStack(spacing: Spacing.sm) {
                ForEach(KaleidoscopeSettings.mirrorChoices, id: \.self) { count in
                    let selected = tint.settings.mirrors == count
                    Button {
                        tint.setMirrors(count)
                    } label: {
                        VStack(spacing: Spacing.xs) {
                            MirrorDiagram(mirrors: count)
                                .stroke(selected ? Skin.kaleidoscope.onAccent : Theme.accent, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                                .frame(width: 26, height: 26)
                            mirrorName(count)
                                .font(.piruLabel(.caption, weight: .semibold))
                                .foregroundStyle(selected ? Skin.kaleidoscope.onAccent : Theme.secondaryLabel)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.sm)
                        .background {
                            RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous)
                                .fill(selected ? Theme.accent : Theme.inputBackground)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func mirrorName(_ count: Int) -> Text {
        switch count {
        case 0: Text("None")
        case 1: Text("One")
        case 4: Text("Four")
        default: Text("Six")
        }
    }

    private var zoom: Binding<Double> {
        Binding(get: { tint.settings.zoom }, set: { tint.setZoom($0) })
    }

    private var speed: Binding<Double> {
        Binding(get: { tint.settings.speed }, set: { tint.setSpeed($0) })
    }

    private var melt: Binding<Double> {
        Binding(get: { tint.settings.melt }, set: { tint.setMelt($0) })
    }

    private var blur: Binding<Double> {
        Binding(get: { tint.settings.blur }, set: { tint.setBlur($0) })
    }

    private var detail: Binding<Double> {
        Binding(get: { tint.settings.detail }, set: { tint.setDetail($0) })
    }

    private var line: Binding<Double> {
        Binding(get: { tint.settings.line }, set: { tint.setLine($0) })
    }
}

/// What a number of mirrors does to a picture, as a diagram: the seams between
/// the wedges, in a ring.
private nonisolated struct MirrorDiagram: Shape {
    let mirrors: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        // One mirror is one seam through the middle; four and six are that
        // many wedges, each with a seam either side.
        let seams = mirrors == 1 ? 1 : mirrors / 2
        for seam in 0 ..< seams {
            let angle = Double(seam) * .pi / Double(max(seams, 1)) + .pi / 2
            let reach = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            path.move(to: CGPoint(x: center.x - reach.x, y: center.y - reach.y))
            path.addLine(to: CGPoint(x: center.x + reach.x, y: center.y + reach.y))
        }
        return path
    }
}

/// A slider drawn in the scene's light: a rail that fills with the arc of
/// colors on show, and a knob to drag.
private struct KaleidoscopeSlider: View {
    let title: LocalizedStringKey
    let lowImage: String
    let highImage: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Where on the wheel this slider's own colors start.
    let hue: Double

    @GestureState private var held = false

    private enum Metrics {
        static let height = 32.0
        static let rail = 6.0
        static let knob = KaleidoscopeKnob.size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(.piruLabel(.subheadline, weight: .semibold))
            HStack(spacing: Spacing.md) {
                Image(systemName: lowImage)
                    .frame(width: 22)
                    .foregroundStyle(Theme.secondaryLabel)
                rail
                Image(systemName: highImage)
                    .frame(width: 22)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityRepresentation {
            Slider(value: $value, in: range) { Text(title) }
        }
    }

    private var rail: some View {
        GeometryReader { proxy in
            let run = max(proxy.size.width - Metrics.knob, 1)
            let share = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let colors = KaleidoscopeLight.arc(from: hue, dark: true).map(\.displayP3.color)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.inputBackground)
                    .frame(height: Metrics.rail)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: share * run + Metrics.knob / 2, height: Metrics.rail)
                KaleidoscopeKnob(color: colors[colors.count - 1], held: held)
                    .offset(x: share * run)
            }
            .frame(height: Metrics.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { drag in
                        let along = min(max((drag.location.x - Metrics.knob / 2) / run, 0), 1)
                        value = range.lowerBound + along * (range.upperBound - range.lowerBound)
                    },
            )
        }
        .frame(height: Metrics.height)
    }
}
