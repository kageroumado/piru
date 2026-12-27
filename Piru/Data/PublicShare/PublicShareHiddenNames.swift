import Foundation

/// The names a public link must not show: every name of a background medication the owner left
/// out, and the catalog's names for a substance the owner relabeled. Free text that mentions
/// one is published with the mention replaced (``redacted(_:)``); a catalog sentence that
/// mentions one is left out (``mentions(_:)``).
///
/// A name of ``Match/wordLength`` characters or more matches anywhere, inside other words too.
/// A shorter one matches unless a neighbor continues the word it starts or ends with: a letter
/// of the same spaced script as the name's edge letter, or a digit beside an edge digit. So
/// "MET" leaves "method" alone and "THC" leaves "THCA", while "THC2", "thc-free", "THCを",
/// "吃了THC" and "THC를" are all hidden. A script written without spaces between words (Han,
/// kana, Hangul, Thai and the like) never continues a word, so a name written in one matches
/// anywhere whatever its length, and a name next to one always matches. Matching ignores case,
/// diacritics and character width (ＴＨＣ is THC).
nonisolated struct PublicShareHiddenNames: Equatable, Sendable {
    private enum Match {
        /// The length from which a name matches inside other words.
        static let wordLength = 4
        static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    }

    /// What a character continues: a run of digits, or a word in one spaced script. Scripts
    /// written without spaces have no class: their words are not delimited by neighbors.
    private enum WordClass: Equatable {
        case digit
        case latin
        case greek
        case cyrillic
        /// A letter of any other spaced script (Armenian, Hebrew, Arabic, Devanagari…).
        case otherSpaced
    }

    /// What stands where a hidden name was.
    static let placeholder = "•••"

    /// The names, longest first, so a longer name is replaced before a shorter one inside it.
    let names: [String]

    init(_ names: some Sequence<String>) {
        var seen: Set<String> = []
        self.names = names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { ($0.count, $1) > ($1.count, $0) }
    }

    /// The names hidden in a snapshot of `published` (each dose with the title the owner's
    /// screen gives it) when `left` was left out of it. A name a published dose is shown under
    /// is never hidden, nor is a left-out medication that is also among the published doses. `relabel` answers the owner's own word for a canonical name.
    @MainActor
    static func of(
        published: [(entry: DoseEntry, title: String)], left: [DoseEntry],
        relabel: @MainActor (String) -> String? = { CustomSubstanceStore.shared.relabel(forCanonicalName: $0) },
    ) -> PublicShareHiddenNames {
        var hidden: [String] = []
        var publishedCanonicals: Set<String> = []
        for (entry, _) in published {
            let substance = SubstanceLibrary.lookup(entry.substance)
            let canonical = substance?.name ?? entry.substance
            publishedCanonicals.insert(canonical.lowercased())
            guard let word = relabel(canonical) else { continue }
            hidden += catalogNames(of: entry, substance: substance, canonical: canonical)
                .filter { $0.caseInsensitiveCompare(word) != .orderedSame }
        }
        // A medication also logged among the published doses is shown under its own title.
        for entry in left {
            let substance = SubstanceLibrary.lookup(entry.substance)
            let canonical = substance?.name ?? entry.substance
            guard !publishedCanonicals.contains(canonical.lowercased()) else { continue }
            hidden += catalogNames(of: entry, substance: substance, canonical: canonical)
                + [DoseTitle.resolve(for: entry)] + [relabel(canonical)].compactMap(\.self)
        }
        let shown = Set(published.map { $0.title.lowercased() })
        return PublicShareHiddenNames(hidden.filter { !shown.contains($0.lowercased()) })
    }

    private static func catalogNames(of entry: DoseEntry, substance: Substance?, canonical: String) -> [String] {
        [canonical, entry.substance] + (substance.map { [$0.displayTitle] + $0.aliases } ?? [])
    }

    /// Whether any of `texts` mentions a hidden name.
    func mentions(_ texts: String?...) -> Bool {
        texts.contains { text in text.map { !ranges(in: $0).isEmpty } ?? false }
    }

    /// `text` with every mention of a hidden name replaced by ``placeholder``.
    func redacted(_ text: String) -> String {
        var result = text
        for range in ranges(in: text).reversed() {
            result.replaceSubrange(range, with: Self.placeholder)
        }
        return result
    }

    /// Every mention in `text`, in order, with overlapping mentions joined.
    private func ranges(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for name in names {
            let short = name.count < Match.wordLength
            var start = text.startIndex
            while start < text.endIndex,
                  let range = text.range(of: name, options: Match.options, range: start ..< text.endIndex) {
                if !short || Self.standsAlone(range, in: text, name: name) { found.append(range) }
                start = text.index(after: range.lowerBound)
            }
        }
        var joined: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        return joined
    }

    /// Whether neither neighbor of `range` continues the word at `name`'s edge on its side.
    private static func standsAlone(_ range: Range<String.Index>, in text: String, name: String) -> Bool {
        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
        let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
        return !continues(before, edge: name.first) && !continues(after, edge: name.last)
    }

    private static func continues(_ neighbor: Character?, edge: Character?) -> Bool {
        guard let neighbor, let edge, let edgeClass = wordClass(of: edge) else { return false }
        return wordClass(of: neighbor) == edgeClass
    }

    private static func wordClass(of character: Character) -> WordClass? {
        guard let scalar = character.unicodeScalars.first else { return nil }
        if scalar.properties.generalCategory == .decimalNumber { return .digit }
        guard character.isLetter else { return nil }
        switch scalar.value {
        case 0x0E00 ... 0x0FFF, // Thai, Lao, Tibetan
             0x1000 ... 0x109F, // Myanmar
             0x1100 ... 0x11FF, // Hangul Jamo
             0x1780 ... 0x17FF, // Khmer
             0x2E80 ... 0x2FDF, // CJK and Kangxi radicals
             0x3000 ... 0x31FF, // CJK symbols, kana, Bopomofo, Hangul compatibility Jamo
             0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF, 0x20000 ... 0x3FFFF, // Han
             0xA960 ... 0xA97F, 0xAC00 ... 0xD7FF, // Hangul
             0xFF66 ... 0xFFDC: // halfwidth katakana and Hangul
            return nil
        case 0x0000 ... 0x024F, 0x1E00 ... 0x1EFF, 0x2C60 ... 0x2C7F, 0xA720 ... 0xA7FF, 0xFF21 ... 0xFF5A:
            return .latin
        case 0x0370 ... 0x03FF, 0x1F00 ... 0x1FFF:
            return .greek
        case 0x0400 ... 0x052F, 0x1C80 ... 0x1C8F, 0x2DE0 ... 0x2DFF, 0xA640 ... 0xA69F:
            return .cyrillic
        default:
            return .otherSpaced
        }
    }
}
