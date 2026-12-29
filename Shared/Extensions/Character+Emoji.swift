import Foundation

nonisolated extension Character {
    /// Drawn as an emoji: a presentation-emoji scalar, or any emoji scalar with
    /// a variation selector or joiner after it. Digits and `#` are emoji
    /// scalars too, but draw as text on their own.
    var isEmojiGlyph: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation
            || (first.properties.isEmoji && unicodeScalars.count > 1)
    }
}
