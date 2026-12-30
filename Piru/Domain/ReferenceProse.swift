import Foundation

/// The reference texts the bundled database carries in English only — what a dose band
/// feels like, reported effects, published dose and timing notes, genetics, drug
/// classes — in the app's language where `localization/ja_reference_translations.py`
/// has them.
///
/// Display only: grouping, matching and search read the English, so translate at the
/// `Text`. Source titles and citations stay as published.
nonisolated enum ReferenceProse {
    /// Keyed by the complete text shown, so a reworded row falls back to its own
    /// English and never shows the translation of a different note.
    static func localized(_ text: String) -> String {
        guard ContentLanguage.current == .ja, !text.isEmpty else { return text }
        return Bundle.main.localizedString(forKey: text, value: text, table: "SubstanceReference")
    }
}
