import SwiftUI

/// Molecular formulas as they are typeset: atom counts in subscript digits
/// ("C₁₁H₁₅NO₂"). A digit that leads the formula or a dot-separated part is a
/// multiplier ("·2H₂O") and stays full size.
nonisolated enum ChemicalFormula {
    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
    ]

    static func typeset(_ formula: String) -> String {
        var out = ""
        var countFollows = false
        for character in formula {
            if countFollows, let sub = subscripts[character] {
                out.append(sub)
                continue
            }
            out.append(character)
            countFollows = character.isLetter || character == ")" || character == "]"
        }
        return out
    }
}

extension ChemicalFormula {
    /// A formula as `Text` in a text style, for a place a skin's type design
    /// reaches.
    ///
    /// The subscript digits are glyphs of their own, and the system's serif
    /// draws them as specks hung below the line, the last one clipped. A
    /// skin's design cannot be set aside for one `Text` (`fontDesign(.default)`
    /// inside the root's design changes nothing), so under a serif design the
    /// counts are ordinary figures, set small and dropped by hand.
    static func text(_ formula: String, style: Font.TextStyle, weight: Font.Weight = .regular) -> Text {
        let font = Font.system(style).weight(weight)
        #if !os(Android)
            if Skin.current.fontDesign == .serif {
                let size = style.defaultPointSize
                var set = AttributedString()
                var countFollows = false
                for character in formula {
                    var piece = AttributedString(String(character))
                    if countFollows, subscripts[character] != nil {
                        piece.font = .piru(size: size * 0.72, weight: weight, relativeTo: style)
                        piece.baselineOffset = -size * 0.2
                    } else {
                        countFollows = character.isLetter || character == ")" || character == "]"
                    }
                    set += piece
                }
                return Text(set).font(font)
            }
        #endif
        return Text(verbatim: typeset(formula)).font(font)
    }
}
