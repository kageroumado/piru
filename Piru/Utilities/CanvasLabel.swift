import SwiftUI

/// A line of text for a `Canvas`, with its font and color as values.
///
/// Android's canvas measures and draws a label from these values; a `Text` there holds its font
/// and color in closures the canvas cannot read, so it can only estimate one. A renderer that
/// sizes anything by its text draws labels.
nonisolated struct CanvasLabel: Hashable {
    var string: String
    var font: CanvasFont
    var color: Color

    init(_ string: String, font: CanvasFont, color: Color) {
        self.string = string
        self.font = font
        self.color = color
    }
}

/// A system font as values: a point size or a text style, with the weight and design set over it.
nonisolated struct CanvasFont: Hashable {
    enum Base: Hashable {
        case size(CGFloat)
        case style(Font.TextStyle)
    }

    var base: Base
    var weight: Font.Weight?
    var design: Font.Design?
    var monospacedDigit = false

    static func system(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil, monospacedDigit: Bool = false) -> CanvasFont {
        CanvasFont(base: .size(size), weight: weight, design: design, monospacedDigit: monospacedDigit)
    }

    static func style(_ style: Font.TextStyle, weight: Font.Weight? = nil, monospacedDigit: Bool = false) -> CanvasFont {
        CanvasFont(base: .style(style), weight: weight, monospacedDigit: monospacedDigit)
    }

    var font: Font {
        var font: Font = switch base {
        case let .size(size): .system(size: size, weight: weight, design: design)
        case let .style(style): .system(style, design: design, weight: weight)
        }
        if monospacedDigit { font = font.monospacedDigit() }
        return font
    }
}

#if !os(Android)
    extension GraphicsContext {
        func resolve(_ label: CanvasLabel) -> ResolvedText {
            resolve(Text(verbatim: label.string).font(label.font.font).foregroundStyle(label.color))
        }

        /// `value` on the display's pixel grid, where views land.
        func snapped(_ value: CGFloat) -> CGFloat {
            let scale = environment.displayScale
            return (value * scale).rounded() / scale
        }

        /// Whether the views around the canvas lay out from the right edge.
        var isRightToLeft: Bool { environment.layoutDirection == .rightToLeft }
    }
#endif
