// SwiftUI's Canvas for Android, where SkipFuseUI has none. The renderer runs against a
// GraphicsContext that records what it draws. Each run of fills, strokes and labels becomes one
// drawing: a buffer of numbers holding every shading, stroke style, path and label with the
// transform, opacity, clip and blend mode in force, which a single Compose node replays
// (Skip/AndroidCanvasComposer.kt). Every Canvas in the shared code draws through this unchanged.
//
// Text comes in two forms. A `CanvasLabel` carries its string, font and color as values: it is
// measured exactly while the renderer runs and drawn by the drawing's own node
// (Skip/AndroidCanvasText.kt). A `Text` keeps its font and color in closures only Compose can
// run, so it is a view stacked between the drawings in the order the renderer drew it, as an
// image is: it keeps its anchor until layout, where Compose places it by its measured size, and
// `measure(in:)` answers the renderer with an estimate from the characters.

import Foundation
import SkipBridge
import SwiftUI

struct Canvas<Symbols: View>: View {
    private let renderer: (inout GraphicsContext, CGSize) -> Void
    @Environment(\.layoutDirection) private var layoutDirection

    init(
        opaque _: Bool = false,
        rendersAsynchronously _: Bool = false,
        renderer: @escaping (inout GraphicsContext, CGSize) -> Void,
    ) where Symbols == EmptyView {
        self.renderer = renderer
    }

    var body: some View {
        GeometryReader { proxy in
            let layers = GraphicsContext.record(size: proxy.size, isRightToLeft: layoutDirection == .rightToLeft) {
                renderer(&$0, proxy.size)
            }
            CanvasLayers(layers: layers, size: proxy.size)
        }
    }
}

/// A canvas that learns its size from its renderer, which draws from the origin and returns the
/// size it filled: a mark whose measurements follow from its text. The view is that size, and
/// takes no geometry pass to find it.
struct SizedCanvas: View {
    let renderer: (inout GraphicsContext) -> CGSize
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        var size = CGSize.zero
        let layers = GraphicsContext.record(size: .zero, isRightToLeft: layoutDirection == .rightToLeft) { size = renderer(&$0) }
        return CanvasLayers(layers: layers, size: size)
    }
}

/// What a renderer recorded, over a canvas of `size`: the one node when it is a single drawing,
/// else its drawings, texts and images stacked in the order drawn.
private struct CanvasLayers: View {
    let layers: [CanvasLayer]
    let size: CGSize

    var body: some View {
        if layers.count == 1, case let .drawing(drawing) = layers[0] {
            drawing.view(size: size)
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(0 ..< layers.count, id: \.self) { index in
                    switch layers[index] {
                    case let .drawing(drawing):
                        drawing.view(size: size)
                    case let .item(item):
                        CanvasItemView(item: item, size: size)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}

/// Nonisolated like SwiftUI's: renderers draw from nonisolated helpers.
nonisolated struct GraphicsContext {
    final class Recording {
        let size: CGSize
        /// Whether the views around the canvas lay out from the right edge.
        let isRightToLeft: Bool
        var layers: [CanvasLayer] = []
        /// The display's metrics, read when the renderer first measures a label or asks.
        lazy var display = CanvasDisplay.current()

        init(size: CGSize, isRightToLeft: Bool) {
            self.size = size
            self.isRightToLeft = isRightToLeft
        }
    }

    enum Shading {
        case color(Color)
        case linear(Gradient, startPoint: CGPoint, endPoint: CGPoint)
        case radial(Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat)
        case conic(Gradient, center: CGPoint, angle: Angle)
        case foreground

        /// A tiled image (skin grain); Compose shapes take no image fill, so it draws nothing.
        static func tiledImage(_: Image, origin _: CGPoint = .zero, sourceRect _: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale _: CGFloat = 1) -> Shading {
            .color(.clear)
        }

        static func conicGradient(_ gradient: Gradient, center: CGPoint, angle: Angle = .zero, options _: GradientOptions = []) -> Shading {
            .conic(gradient, center: center, angle: angle)
        }

        static func style(_ style: some ShapeStyle) -> Shading {
            if let color = style as? Color { return .color(color) }
            return .foreground
        }

        static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint, options _: GradientOptions = []) -> Shading {
            .linear(gradient, startPoint: startPoint, endPoint: endPoint)
        }

        static func radialGradient(
            _ gradient: Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat, options _: GradientOptions = [],
        ) -> Shading {
            .radial(gradient, center: center, startRadius: startRadius, endRadius: endRadius)
        }
    }

    struct GradientOptions: OptionSet {
        let rawValue: Int
        static let `repeat` = GradientOptions(rawValue: 1)
        static let mirror = GradientOptions(rawValue: 2)
        static let linearColor = GradientOptions(rawValue: 4)
    }

    /// `code` is the number the composer reads; `plusDarker` has no Compose mode and draws as
    /// `normal`.
    struct BlendMode: Equatable {
        let code: Int
        static let normal = BlendMode(code: 0)
        static let multiply = BlendMode(code: 1)
        static let screen = BlendMode(code: 2)
        static let overlay = BlendMode(code: 3)
        static let darken = BlendMode(code: 4)
        static let lighten = BlendMode(code: 5)
        static let plusLighter = BlendMode(code: 6)
        static let plusDarker = BlendMode(code: 0)
        static let softLight = BlendMode(code: 7)
        static let hardLight = BlendMode(code: 8)
        static let colorDodge = BlendMode(code: 9)
        static let colorBurn = BlendMode(code: 10)
        static let color = BlendMode(code: 11)
        static let difference = BlendMode(code: 12)
        static let destinationOut = BlendMode(code: 13)
        static let destinationIn = BlendMode(code: 14)
        static let sourceAtop = BlendMode(code: 15)
        static let destinationOver = BlendMode(code: 16)
    }

    struct ClipOptions: OptionSet {
        let rawValue: Int
        static let inverse = ClipOptions(rawValue: 1)
    }

    struct ResolvedText {
        enum Content {
            case text(Text)
            case label(CanvasLabel)
        }

        let content: Content
        var shading: Shading = .foreground
        /// The direction a label's line is laid out in: its canvas's.
        var isRightToLeft = false

        /// A label's own size, cut to `size`'s width when it runs past it. For a `Text`, an
        /// estimate: Compose measures it only at layout, after the renderer has run.
        func measure(in size: CGSize) -> CGSize {
            switch content {
            case let .text(text):
                CGSize(width: min(size.width, text.estimatedWidth), height: min(size.height, 16))
            case let .label(label):
                CanvasLabelMetrics.fitting(label, width: size.width, rightToLeft: isRightToLeft).size
            }
        }

        func firstBaseline(in size: CGSize) -> CGFloat {
            switch content {
            case .text: 12
            case let .label(label): CanvasLabelMetrics.fitting(label, width: size.width, rightToLeft: isRightToLeft).baseline
            }
        }

        /// A label is one line.
        func lastBaseline(in size: CGSize) -> CGFloat { firstBaseline(in: size) }
    }

    struct ResolvedImage {
        let image: Image
        var shading: Shading = .foreground
        var size: CGSize { CGSize(width: 24, height: 24) }
        var baseline: CGFloat { 24 }
    }

    let recording: Recording
    /// A default environment: the renderer runs outside any view's.
    var environment: EnvironmentValues { EnvironmentValues() }
    /// `value` on the display's pixel grid, where views land. Half a pixel goes up, as Compose
    /// rounds a layout, and so does a half that arithmetic left a hair short.
    func snapped(_ value: CGFloat) -> CGFloat {
        let scale = recording.display.scale
        return (value * scale + 0.501).rounded(.down) / scale
    }
    /// Whether the views around the canvas lay out from the right edge.
    var isRightToLeft: Bool { recording.isRightToLeft }
    /// How far the user's text size scales a font, and with it a symbol sized by one.
    var fontScale: CGFloat { recording.display.fontScale }
    var transform: CGAffineTransform = .identity
    var opacity: Double = 1
    var blendMode: BlendMode = .normal
    private var clip: Path?
    /// Rects cut out of the drawable area by inverse clips, in canvas coordinates.
    private var clipHoles: [CGRect] = []

    static func record(size: CGSize, isRightToLeft: Bool, _ renderer: (inout GraphicsContext) -> Void) -> [CanvasLayer] {
        var context = GraphicsContext(recording: Recording(size: size, isRightToLeft: isRightToLeft))
        renderer(&context)
        return context.recording.layers
    }

    private init(recording: Recording) {
        self.recording = recording
    }

    // MARK: Transform and state

    mutating func translateBy(x: CGFloat, y: CGFloat) {
        transform = CGAffineTransform(translationX: x, y: y).concatenating(transform)
    }

    mutating func scaleBy(x: CGFloat, y: CGFloat) {
        transform = CGAffineTransform(scaleX: x, y: y).concatenating(transform)
    }

    mutating func rotate(by angle: Angle) {
        transform = CGAffineTransform(rotationAngle: CGFloat(angle.radians)).concatenating(transform)
    }

    /// A clip replaces the one before it. An inverse clip cuts the path's bounding rect out of
    /// the current clip (the whole canvas when there is none), and successive ones add up.
    mutating func clip(to path: Path, style _: FillStyle = FillStyle(), options: ClipOptions = []) {
        if options.contains(.inverse) {
            clipHoles.append(path.applying(transform).boundingRect)
        } else {
            clip = path.applying(transform)
            clipHoles = []
        }
    }

    /// The clip each draw carries. With holes, it is the current clip's bounding rect traced
    /// one way and each hole traced the other: Compose clips by the nonzero rule, under which an
    /// opposite winding is a hole. Holes are expected not to overlap one another; where two do,
    /// the overlap shows through.
    private func itemClip(canvasSize: CGSize) -> Path? {
        guard !clipHoles.isEmpty else { return clip }
        let outer = clip?.boundingRect
            ?? CGRect(origin: .zero, size: canvasSize).insetBy(dx: -canvasSize.width, dy: -canvasSize.height)
        var path = Path()
        path.move(to: CGPoint(x: outer.minX, y: outer.minY))
        path.addLine(to: CGPoint(x: outer.maxX, y: outer.minY))
        path.addLine(to: CGPoint(x: outer.maxX, y: outer.maxY))
        path.addLine(to: CGPoint(x: outer.minX, y: outer.maxY))
        path.closeSubpath()
        for hole in clipHoles {
            path.move(to: CGPoint(x: hole.minX, y: hole.minY))
            path.addLine(to: CGPoint(x: hole.minX, y: hole.maxY))
            path.addLine(to: CGPoint(x: hole.maxX, y: hole.maxY))
            path.addLine(to: CGPoint(x: hole.maxX, y: hole.minY))
            path.closeSubpath()
        }
        return path
    }

    func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
        var layer = self
        try content(&layer)
    }

    /// A layer filter. Only skins use one, and Android wears no skin, so nothing is drawn through it.
    struct Filter {
        static func blur(radius _: CGFloat) -> Filter { Filter() }
    }

    func addFilter(_: Filter) {}

    // MARK: Drawing

    func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {
        drawing().fill(path, shading, evenOdd: style.isEOFilled, transform: transform)
    }

    func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        drawing().stroke(path, shading, style, transform: transform)
    }

    func resolve(_ text: Text) -> ResolvedText {
        ResolvedText(content: .text(text))
    }

    func resolve(_ label: CanvasLabel) -> ResolvedText {
        // The first label of a recording finds out whether the text size changed under the
        // measurements kept from earlier ones.
        _ = recording.display
        return ResolvedText(content: .label(label), shading: .color(label.color), isRightToLeft: isRightToLeft)
    }

    func resolve(_ image: Image) -> ResolvedImage {
        ResolvedImage(image: image)
    }

    func draw(_ text: Text, at point: CGPoint, anchor: UnitPoint = .center) {
        draw(resolve(text), at: point, anchor: anchor)
    }

    func draw(_ text: ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) {
        switch text.content {
        case let .label(label):
            draw(label, text.shading, at: point, anchor: anchor, width: .infinity)
        case let .text(content):
            let rotation = rotation
            guard rotation.radians != 0 else {
                append(.text(content, text.shading, point.applying(transform), anchor, .zero))
                return
            }
            // Rotated text turns about its center, which sits at its estimated offset from the anchor.
            let size = text.measure(in: CGSize(width: 10_000, height: 10_000))
            let center = CGPoint(x: point.x + (0.5 - anchor.x) * size.width, y: point.y + (0.5 - anchor.y) * size.height)
            append(.text(content, text.shading, center.applying(transform), .center, rotation))
        }
    }

    /// A label starts at the rect's top leading corner and is cut at its width; a `Text` is
    /// centered in it.
    func draw(_ text: ResolvedText, in rect: CGRect) {
        switch text.content {
        case let .label(label):
            draw(label, text.shading, at: rect.origin, anchor: .topLeading, width: rect.width)
        case .text:
            draw(text, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
    }

    /// A transform moves and turns a label; its size is its font's.
    private func draw(_ label: CanvasLabel, _ shading: Shading, at point: CGPoint, anchor: UnitPoint, width: CGFloat) {
        let metrics = CanvasLabelMetrics.fitting(label, width: width, rightToLeft: isRightToLeft)
        // A label with no room draws nothing.
        guard metrics.cutWidth != 0 else { return }
        let color = if case let .color(color) = shading { color } else { label.color }
        drawing().label(
            label,
            color: color,
            anchor: point.applying(transform),
            offset: CGPoint(x: -anchor.x * metrics.size.width, y: -anchor.y * metrics.size.height),
            rotation: rotation,
            maxWidth: metrics.cutWidth ?? 0,
        )
    }

    func draw(_ image: Image, in rect: CGRect, style _: FillStyle = FillStyle()) {
        append(.image(image, .foreground, rect.applying(transform)))
    }

    func draw(_ image: ResolvedImage, in rect: CGRect, style _: FillStyle = FillStyle()) {
        append(.image(image.image, image.shading, rect.applying(transform)))
    }

    func draw(_ image: Image, at point: CGPoint, anchor: UnitPoint = .center) {
        draw(resolve(image), at: point, anchor: anchor)
    }

    func draw(_ image: ResolvedImage, at point: CGPoint, anchor: UnitPoint = .center) {
        let size = image.size
        let origin = CGPoint(x: point.x - anchor.x * size.width, y: point.y - anchor.y * size.height)
        draw(image, in: CGRect(origin: origin, size: size))
    }

    private var rotation: Angle {
        .radians(Double(atan2(transform.b, transform.a)))
    }

    /// The drawing the next fill or stroke goes into, with the context's opacity, clip and blend
    /// mode set on it: the one in progress, or a new one once a text or image has been drawn
    /// over it.
    private func drawing() -> CanvasDrawing {
        let drawing: CanvasDrawing
        if case let .drawing(last)? = recording.layers.last {
            drawing = last
        } else {
            drawing = CanvasDrawing()
            recording.layers.append(.drawing(drawing))
        }
        drawing.set(opacity: opacity, clip: itemClip(canvasSize: recording.size), blendMode: blendMode)
        return drawing
    }

    private func append(_ kind: CanvasItem.Kind) {
        // A text or image is a view of its own, composited over the page: a blend against what
        // the canvas already holds has nothing to act on there.
        guard blendMode == .normal else { return }
        recording.layers.append(.item(CanvasItem(kind: kind, opacity: opacity, clip: itemClip(canvasSize: recording.size))))
    }
}

nonisolated enum CanvasLayer {
    case drawing(CanvasDrawing)
    case item(CanvasItem)
}

/// A run of fills, strokes and labels as the numbers `AndroidCanvasComposer` replays, in points.
/// A color is its index in `colors`, which Compose resolves (an asset or semantic color has no
/// components until then), and a label's string its index in `strings`. A path combined from
/// two others has no elements to write; it goes by its index in `javaPaths`.
///
///     opacity:  1, alpha
///     clip:     2 (none) | 3, path
///     blend:    4, mode
///     fill:     5, even-odd, shading, path
///     stroke:   6, width, cap, join, miter limit, dash phase, dash count, dashes…, shading, path
///     label:    7, string, anchor x, y, offset x, y, degrees, max width (0 for none), font, color
///     font:     0, size, weight, design | 1, text style, weight, design
///     shading:  0, color | 1, x0, y0, x1, y1, stops | 2, cx, cy, r0, r1, stops | 3, cx, cy, degrees, stops
///     stops:    count, (color, location)…
///     path:     0, count, (0 move x y | 1 line x y | 2 quad cx cy x y | 3 cubic c1x c1y c2x c2y x y | 4 close)… | 1, index
final nonisolated class CanvasDrawing {
    private var numbers: [Float] = []
    private var colors: [Color] = []
    private var colorIndexes: [Color: Int] = [:]
    private var javaPaths: [Path] = []
    private var strings: [String] = []
    /// Whether any draw blends against what the canvas already holds, which Compose can do
    /// only inside the canvas's own offscreen layer.
    private var blends = false
    private var opacity = 1.0
    private var clip: Path?
    private var blendMode = GraphicsContext.BlendMode.normal

    func set(opacity: Double, clip: Path?, blendMode: GraphicsContext.BlendMode) {
        if opacity != self.opacity {
            self.opacity = opacity
            numbers.append(1)
            numbers.append(Float(opacity))
        }
        if clip != self.clip {
            self.clip = clip
            if let clip {
                numbers.append(3)
                write(clip, transform: .identity)
            } else {
                numbers.append(2)
            }
        }
        if blendMode != self.blendMode {
            self.blendMode = blendMode
            blends = blends || blendMode != .normal
            numbers.append(4)
            numbers.append(Float(blendMode.code))
        }
    }

    func fill(_ path: Path, _ shading: GraphicsContext.Shading, evenOdd: Bool, transform: CGAffineTransform) {
        numbers.append(5)
        numbers.append(evenOdd ? 1 : 0)
        write(shading, transform: transform)
        write(path, transform: transform)
    }

    func stroke(_ path: Path, _ shading: GraphicsContext.Shading, _ style: StrokeStyle, transform: CGAffineTransform) {
        let scale = Self.scale(of: transform)
        numbers.append(6)
        numbers.append(Float(style.lineWidth * scale))
        numbers.append(Float(style.lineCap.rawValue))
        numbers.append(Float(style.lineJoin.rawValue))
        numbers.append(Float(style.miterLimit))
        numbers.append(Float(style.dashPhase * scale))
        numbers.append(Float(style.dash.count))
        for length in style.dash {
            numbers.append(Float(length * scale))
        }
        write(shading, transform: transform)
        write(path, transform: transform)
    }

    /// A label whose `anchor` point is already placed; `offset` leads from it to the label's
    /// top leading corner, and the label turns about the anchor.
    func label(_ label: CanvasLabel, color: Color, anchor: CGPoint, offset: CGPoint, rotation: Angle, maxWidth: CGFloat) {
        numbers.append(7)
        numbers.append(Float(strings.count))
        strings.append(label.string)
        write(anchor, transform: .identity)
        write(offset, transform: .identity)
        numbers.append(Float(rotation.degrees))
        numbers.append(Float(maxWidth))
        for code in label.font.codes {
            numbers.append(Float(code))
        }
        numbers.append(index(of: color))
    }

    /// The Compose node that replays the drawing over a canvas of `size`.
    @MainActor
    func view(size: CGSize) -> some View {
        let program = numbers.withUnsafeBufferPointer { Data(buffer: $0) }
        let palette = colors.map(\.Java_view) as [Any]
        let paths = javaPaths.map(\.Java_view) as [Any]
        let strings = strings as [Any]
        let width = Double(size.width)
        let height = Double(size.height)
        let blends = blends
        return ComposeView {
            try! AnyDynamicObject(
                className: "piru.module.AndroidCanvasComposer", program, palette, paths, strings, width, height, blends,
            )
        }
    }

    /// How much a transform scales lengths (a stroke's width, a gradient's radius).
    private static func scale(of transform: CGAffineTransform) -> CGFloat {
        let scale = sqrt(abs(transform.a * transform.d - transform.b * transform.c))
        return scale == 0 ? 1 : scale
    }

    private func index(of color: Color) -> Float {
        if let index = colorIndexes[color] { return Float(index) }
        colorIndexes[color] = colors.count
        colors.append(color)
        return Float(colors.count - 1)
    }

    private func write(_ point: CGPoint, transform: CGAffineTransform) {
        let placed = transform.isIdentity ? point : point.applying(transform)
        numbers.append(Float(placed.x))
        numbers.append(Float(placed.y))
    }

    private func write(_ gradient: Gradient) {
        numbers.append(Float(gradient.stops.count))
        for stop in gradient.stops {
            numbers.append(index(of: stop.color))
            numbers.append(Float(stop.location))
        }
    }

    private func write(_ shading: GraphicsContext.Shading, transform: CGAffineTransform) {
        switch shading {
        case let .color(color):
            numbers.append(0)
            numbers.append(index(of: color))
        case .foreground:
            numbers.append(0)
            numbers.append(index(of: .primary))
        case let .linear(gradient, startPoint, endPoint):
            numbers.append(1)
            write(startPoint, transform: transform)
            write(endPoint, transform: transform)
            write(gradient)
        case let .radial(gradient, center, startRadius, endRadius):
            let scale = Self.scale(of: transform)
            numbers.append(2)
            write(center, transform: transform)
            numbers.append(Float(startRadius * scale))
            numbers.append(Float(endRadius * scale))
            write(gradient)
        case let .conic(gradient, center, angle):
            numbers.append(3)
            write(center, transform: transform)
            numbers.append(Float(angle.degrees + Double(atan2(transform.b, transform.a)) * 180 / .pi))
            write(gradient)
        }
    }

    private func write(_ path: Path, transform: CGAffineTransform) {
        guard let elements = path.elements else {
            numbers.append(1)
            numbers.append(Float(javaPaths.count))
            javaPaths.append(transform.isIdentity ? path : path.applying(transform))
            return
        }
        numbers.append(0)
        numbers.append(Float(elements.count))
        for element in elements {
            switch element {
            case let .move(to: end):
                numbers.append(0)
                write(end, transform: transform)
            case let .line(to: end):
                numbers.append(1)
                write(end, transform: transform)
            case let .quadCurve(to: end, control: control):
                numbers.append(2)
                write(control, transform: transform)
                write(end, transform: transform)
            case let .curve(to: end, control1: control1, control2: control2):
                numbers.append(3)
                write(control1, transform: transform)
                write(control2, transform: transform)
                write(end, transform: transform)
            case .closeSubpath:
                numbers.append(4)
            }
        }
    }
}

/// The display a recording draws for.
nonisolated struct CanvasDisplay: Equatable {
    /// Pixels per point.
    var scale: CGFloat = 1
    /// How far the user's text size scales a font.
    var fontScale: CGFloat = 1
    /// What the system's Bold Text setting adds to every font weight.
    var fontWeightAdjustment = 0

    /// The device's metrics now. A change since the last recording drops the label
    /// measurements kept from it.
    static func current() -> CanvasDisplay {
        var display = CanvasDisplay()
        if let parts = (try? CanvasLabelMetrics.kotlin?.displayMetrics() as String?)?.split(separator: ","), parts.count == 3,
           let scale = Double(parts[0]), let fontScale = Double(parts[1]), let adjustment = Int(parts[2]), scale > 0 {
            display = CanvasDisplay(scale: CGFloat(scale), fontScale: CGFloat(fontScale), fontWeightAdjustment: adjustment)
        }
        CanvasLabelMetrics.adopt(display)
        return display
    }
}

/// A label's measurements in points, as Compose lays it out on one line. They are kept per
/// label and width: the strip measures the same hours, names and doses for every day it draws.
nonisolated struct CanvasLabelMetrics {
    var size: CGSize = .zero
    var baseline: CGFloat = 0
    /// The width the label is cut at, ending in an ellipsis, when it ran past the width it was
    /// measured in. Zero is a label given no room at all.
    var cutWidth: CGFloat?

    private struct Key: Hashable {
        let string: String
        let font: CanvasFont
        /// Zero for the label's own width.
        let width: CGFloat
        let rightToLeft: Bool
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var kept: [Key: CanvasLabelMetrics] = [:]
    private nonisolated(unsafe) static var display = CanvasDisplay()

    static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidCanvasText")
    }

    static func adopt(_ display: CanvasDisplay) {
        lock.withLock {
            guard display != self.display else { return }
            self.display = display
            kept = [:]
        }
    }

    /// The label on one line no wider than `width`.
    static func fitting(_ label: CanvasLabel, width: CGFloat, rightToLeft: Bool) -> CanvasLabelMetrics {
        let natural = measured(label, width: 0, rightToLeft: rightToLeft)
        guard width.isFinite, natural.size.width > width else { return natural }
        // Kotlin reads a width of 0 as none, so a label with no room is never measured there.
        guard width > 0 else {
            return CanvasLabelMetrics(size: CGSize(width: 0, height: natural.size.height), baseline: natural.baseline, cutWidth: 0)
        }
        var cut = measured(label, width: width, rightToLeft: rightToLeft)
        cut.cutWidth = width
        return cut
    }

    private static func measured(_ label: CanvasLabel, width: CGFloat, rightToLeft: Bool) -> CanvasLabelMetrics {
        let key = Key(string: label.string, font: label.font, width: width, rightToLeft: rightToLeft)
        if let metrics = lock.withLock({ kept[key] }) { return metrics }
        let codes = label.font.codes
        var metrics = CanvasLabelMetrics()
        if let parts = (try? kotlin?.measure(label.string, codes[0], codes[1], codes[2], codes[3], Double(width), rightToLeft ? 1.0 : 0.0) as String?)?
            .split(separator: ",").compactMap({ Double($0) }), parts.count == 3 {
            metrics = CanvasLabelMetrics(size: CGSize(width: parts[0], height: parts[1]), baseline: CGFloat(parts[2]))
        }
        lock.withLock { kept[key] = metrics }
        return metrics
    }
}

private nonisolated extension CanvasFont {
    /// The font as the four numbers `AndroidCanvasText.style` reads: its kind (0 a size, 1 a
    /// text style), the size or the style, the weight and the design. A weight or design left
    /// to the base font is a code outside Compose's table.
    var codes: [Double] {
        let unset = 99.0
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        let weight = weight.flatMap { weights.firstIndex(of: $0) }.map { Double($0 - 3) } ?? unset
        let design: Double = switch design {
        case .default?: 0
        case .serif?: 1
        case .rounded?: 2
        case .monospaced?: 3
        default: unset
        }
        switch base {
        case let .size(size):
            return [0, Double(size), weight, design]
        case let .style(style):
            return [1, Double(style.rawValue), weight, design]
        }
    }
}

/// A drawn text or image, laid out as a view.
nonisolated struct CanvasItem {
    enum Kind {
        /// The text, its shading, the point its anchor lands on, the anchor, its rotation.
        case text(Text, GraphicsContext.Shading, CGPoint, UnitPoint, Angle)
        case image(Image, GraphicsContext.Shading, CGRect)
    }

    let kind: Kind
    let opacity: Double
    let clip: Path?
}

private struct CanvasItemView: View {
    let item: CanvasItem
    let size: CGSize

    var body: some View {
        content
            .opacity(item.opacity)
            .clipShape(item.clip ?? Path(CGRect(origin: .zero, size: size)))
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case let .text(text, shading, point, anchor, rotation):
            anchoredText(textView(text, shading).fixedSize().rotationEffect(rotation), at: point, anchor: anchor)
        case let .image(image, shading, rect):
            imageView(image, shading)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    /// The text with its anchor on `point`, placed by the size Compose measures. It sits in a
    /// frame as large as the canvas, aligned to the anchor's side on each axis, and the frame is
    /// centered so that its aligned edge (or its center) falls on the point. An anchor between an
    /// edge and the center goes to the nearer of the two.
    private func anchoredText(_ text: some View, at point: CGPoint, anchor: UnitPoint) -> some View {
        let horizontal = Self.snapped(anchor.x)
        let vertical = Self.snapped(anchor.y)
        let frame = CGSize(width: max(size.width, 64), height: max(size.height, 32))
        return text
            .frame(width: frame.width, height: frame.height, alignment: Self.alignment(horizontal, vertical))
            .position(x: point.x + (0.5 - horizontal) * frame.width, y: point.y + (0.5 - vertical) * frame.height)
    }

    private static func snapped(_ fraction: CGFloat) -> CGFloat {
        fraction < 0.25 ? 0 : fraction > 0.75 ? 1 : 0.5
    }

    private static func alignment(_ horizontal: CGFloat, _ vertical: CGFloat) -> Alignment {
        switch (horizontal, vertical) {
        case (0, 0): .topLeading
        case (0.5, 0): .top
        case (1, 0): .topTrailing
        case (0, 1): .bottomLeading
        case (0.5, 1): .bottom
        case (1, 1): .bottomTrailing
        case (0, _): .leading
        case (1, _): .trailing
        default: .center
        }
    }

    @ViewBuilder
    private func textView(_ text: Text, _ shading: GraphicsContext.Shading) -> some View {
        if case let .color(color) = shading { text.foregroundStyle(color) } else { text }
    }

    @ViewBuilder
    private func imageView(_ image: Image, _ shading: GraphicsContext.Shading) -> some View {
        if case let .color(color) = shading {
            image.resizable().foregroundStyle(color)
        } else {
            image.resizable()
        }
    }
}

private nonisolated extension Text {
    /// The width the text takes at the sizes the renderers draw labels in (8 to 11 points): an
    /// average advance per character, about twice that for a full-width (CJK) one.
    var estimatedWidth: CGFloat {
        estimatedString.reduce(0) { width, character in
            let fullWidth = character.unicodeScalars.first.map { $0.properties.isIdeographic || $0.value >= 0xFF00 } ?? false
            return width + (fullWidth ? 11 : 5.8)
        }
    }

    /// The characters the text shows, as near as Swift knows them before Compose resolves the
    /// string: its verbatim string, or its key's pattern with the interpolated values in place.
    /// SkipFuseUI keeps both in the text's spec, which Mirror can read.
    private var estimatedString: String {
        guard let spec = Self.child("spec", of: self) else { return "" }
        if let verbatim = Self.child("verbatim", of: spec) as? String {
            return verbatim
        }
        guard let key = Self.child("key", of: spec), let interpolation = Self.child("interpolation", of: key),
              let pattern = Self.child("pattern", of: interpolation) as? String
        else { return "" }
        return Self.formatted(pattern, Self.child("values", of: interpolation) as? [Any] ?? [])
    }

    /// The stored property named `label`, with an optional around it (or around `value`) looked
    /// through.
    private static func child(_ label: String, of value: Any) -> Any? {
        guard let found = unwrapped(value).flatMap({ container in
            Mirror(reflecting: container).children.first { $0.label == label }?.value
        }) else { return nil }
        return unwrapped(found)
    }

    private static func unwrapped(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .optional else { return value }
        return mirror.children.first?.value
    }

    /// `pattern` with each format specifier replaced by the next value, and `%%` by `%`.
    private static func formatted(_ pattern: String, _ values: [Any]) -> String {
        var result = ""
        var remaining = values[...]
        var characters = pattern.makeIterator()
        while let character = characters.next() {
            guard character == "%" else {
                result.append(character)
                continue
            }
            while let next = characters.next() {
                if next == "%" {
                    result.append("%")
                    break
                }
                // Length modifiers (`ll`, `h`, …) lead up to the conversion letter.
                if next.isLetter, !"lhqzjt".contains(next) {
                    if let value = remaining.popFirst() { result += String(describing: value) }
                    break
                }
            }
        }
        return result
    }
}
