import Foundation

extension String {
    /// Whether the string contains any CJK Han character — used to push Chinese
    /// aliases to the end of "Also known as" in a non-Chinese UI.
    var containsHan: Bool {
        unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
    }
}

extension String {
    /// The string with its first character uppercased: the vocabulary stores
    /// names in lowercase ("body load").
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

nonisolated extension String {
    /// The string with surrounding whitespace removed, or `nil` when nothing is left: a field
    /// holding only spaces names nothing.
    var nonBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

nonisolated extension String? {
    /// The value with surrounding whitespace removed, or `nil` when there is none or nothing is
    /// left: a link's `notes=` or `unit=` with no text names no field.
    var nonBlank: String? {
        self?.nonBlank
    }
}

extension String? {
    /// The country whose boxes and units the first run speaks in.
    static var firstRunRegion: String? {
        Locale.current.region?.identifier
    }
}
