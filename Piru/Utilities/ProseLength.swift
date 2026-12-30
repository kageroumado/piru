import Foundation

/// How much room a text takes, counted in Latin letters. A Chinese, Japanese or Korean
/// character is about two of them wide, so a cutoff written for English prose compared
/// with a bare `count` lets twice the lines through in those languages.
nonisolated enum ProseLength {
    static func width(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + (isWide($1) ? 2 : 1) }
    }

    /// Whether `text` takes more room than `latinLetters` letters do.
    static func exceeds(_ latinLetters: Int, _ text: String) -> Bool {
        width(text) > latinLetters
    }

    private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100 ... 0x115F, 0x2E80 ... 0xA4CF, 0xAC00 ... 0xD7A3, 0xF900 ... 0xFAFF,
             0xFE30 ... 0xFE4F, 0xFF00 ... 0xFF60: true
        default: false
        }
    }
}
