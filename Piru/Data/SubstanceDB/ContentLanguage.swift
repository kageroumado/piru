import Foundation
import Synchronization

/// The app's resolved content language for substance text. The requested side
/// of locale resolution — stored rows may also be `und` (undetermined), which
/// the resolver treats as an English-tier fallback. Carries the SQL fragments
/// for locale-first text resolution so every text table resolves the same way.
///
/// Spanish, French, Korean, Brazilian Portuguese, Russian and Turkish are UI
/// languages whose substance *text* resolves as English — the bundled DB carries
/// no prose in them — so only their substance titles differ (see
/// ``LocalizedSubstanceName``).
/// Japanese and Korean also resolve database prose as English. The pharmacology
/// card translates known mechanism text after source resolution.
/// Every text resolver gates on ``isChinese``, never on `!= .en`.
nonisolated enum ContentLanguage: String {
    case en
    case es
    case fr
    case ja
    case ko
    case ptBR = "pt-BR"
    case ru
    case tr
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"

    var isChinese: Bool {
        self == .zhHans || self == .zhHant
    }

    var isKorean: Bool {
        self == .ko
    }

    /// Whether a reader of this UI language can read every letter of `text`:
    /// Latin, and the Greek of chemical prefixes ("β-keto-amphetamine"), in every
    /// language; Han ideographs in Chinese and Japanese, kana in Japanese, and
    /// Hangul in Korean. Digits, punctuation and other non-letters belong to
    /// every script.
    func writesScript(of text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            !scalar.properties.isAlphabetic
                || Self.isLatinOrGreek(scalar)
                || ((isChinese || self == .ja) && scalar.properties.isIdeographic)
                || (isKorean && Self.isHangul(scalar))
                || (self == .ja && KanaQuery.isKana(scalar))
        }
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100 ... 0x11FF, // Hangul Jamo
             0x3130 ... 0x318F, // Hangul Compatibility Jamo
             0xA960 ... 0xA97F, // Hangul Jamo Extended-A
             0xAC00 ... 0xD7FF: // Hangul Syllables and Jamo Extended-B
            true
        default:
            false
        }
    }

    private static func isLatinOrGreek(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0000 ... 0x03FF, // Basic Latin through Greek and Coptic (with IPA and combining marks)
             0x1E00 ... 0x1FFF, // Latin Extended Additional, Greek Extended
             0x2C60 ... 0x2C7F, // Latin Extended-C
             0xA720 ... 0xA7FF, // Latin Extended-D
             0xFF21 ... 0xFF3A, 0xFF41 ... 0xFF5A: // fullwidth Latin letters
            true
        default:
            false
        }
    }

    /// The content language of the language the app runs in (``AppLanguageRuntime``,
    /// which follows Settings ▸ Language and iOS's per-app language). Held rather
    /// than derived per read: this sits on the per-row render path, and
    /// ``refresh()`` updates it when the language changes in the running app.
    static var current: ContentLanguage {
        held.withLock { $0 }
    }

    private static let held = Mutex(ContentLanguage(localization: AppLanguageRuntime.localization))

    /// Re-read the language in effect. Called after ``AppLanguageRuntime/apply(_:)``.
    static func refresh() {
        held.withLock { $0 = ContentLanguage(localization: AppLanguageRuntime.localization) }
    }

    /// Map a localization identifier ("es-419", "zh-HK", "Base") to a content
    /// language; anything unrecognized is English.
    init(localization: String) {
        let id = localization.lowercased()
        if id.hasPrefix("es") {
            self = .es
        } else if id.hasPrefix("fr") {
            self = .fr
        } else if id == "ja" || id.hasPrefix("ja-") || id.hasPrefix("ja_") {
            self = .ja
        } else if id.hasPrefix("ko") {
            self = .ko
        } else if id.hasPrefix("pt") {
            self = .ptBR
        } else if id.hasPrefix("ru") {
            self = .ru
        } else if id.hasPrefix("tr") {
            self = .tr
        } else if id.hasPrefix("zh") {
            let traditional = ["hant", "tw", "hk", "mo"].contains { id.contains($0) }
            self = traditional ? .zhHant : .zhHans
        } else {
            self = .en
        }
    }

    /// Language-aware `WHERE`/`ORDER BY` fragments for a text table's `language`
    /// column. In Chinese, matching-language text floats above source priority
    /// (exact variant first, then any zh), falling back to English when no zh
    /// row exists. In English, raw zh is excluded — only English (and FreeOD's
    /// machine-translated en rows) show. `rawValue` is a fixed enum literal, so
    /// interpolating it carries no injection risk.
    func clauses(column col: String) -> (whereAnd: String, orderPrefix: String) {
        if isChinese {
            return ("", "(\(col) = '\(rawValue)') DESC, (\(col) LIKE 'zh%') DESC, ")
        }
        return (" AND \(col) IN ('en', 'und') ", "")
    }
}
