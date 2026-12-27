import Foundation

/// The names a public link must not show: every name of a background medication the owner left
/// out, and the catalog's names for a substance the owner relabeled. Free text that mentions
/// one is published with the mention replaced (``redacted(_:)``); a catalog sentence that
/// mentions one is left out (``mentions(_:)``).
///
/// A name shorter than ``Match/wordLength`` characters matches only as a whole word, with no
/// letter or digit on either side, so "MET" leaves "method" alone. A longer name matches
/// anywhere, inside other words too. Both ignore case and diacritics.
nonisolated struct PublicShareHiddenNames: Equatable, Sendable {
    private enum Match {
        /// The length from which a name matches inside other words.
        static let wordLength = 4
        static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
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
            let wholeWord = name.count < Match.wordLength
            var start = text.startIndex
            while start < text.endIndex,
                  let range = text.range(of: name, options: Match.options, range: start ..< text.endIndex) {
                if !wholeWord || Self.isWord(range, in: text) { found.append(range) }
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

    /// Whether no letter or digit touches `range` on either side.
    private static func isWord(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
        let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
        return [before, after].allSatisfy { character in
            character.map { !$0.isLetter && !$0.isNumber } ?? true
        }
    }
}
