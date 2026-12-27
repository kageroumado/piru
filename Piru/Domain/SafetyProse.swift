import Foundation

/// The safety prose the bundled database carries in English only — the Mix With Care
/// rows, the myths, the water & heat guidance, the off-target warnings — in the app's
/// language where `localization/ja_safety_translations.py` has it.
///
/// Display only: the card's own logic reads the English, so translate at the `Text`.
nonisolated enum SafetyProse {
    /// Keyed by the complete text shown, so a reworded row falls back to its own
    /// English and never shows the translation of a different warning.
    static func localized(_ text: String) -> String {
        guard ContentLanguage.current == .ja, !text.isEmpty else { return text }
        return Bundle.main.localizedString(forKey: text, value: text, table: "SubstanceSafety")
    }

    /// A row's title, which names either a class ("Blood thinners") or a single
    /// substance ("Lithium"); the substance follows the English-names setting.
    static func title(_ name: String) -> String {
        let translated = localized(name)
        guard translated == name else { return translated }
        return LocalizedSubstanceName.resolve(canonicalName: name) ?? name
    }
}
