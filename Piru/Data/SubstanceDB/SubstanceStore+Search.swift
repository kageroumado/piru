import Foundation

/// One ranked search hit: the resolved substance plus the name the query
/// actually matched.
///
/// `matchedAlias` is the load-bearing half. A user searching "Concerta" gets
/// substance 459 (Methylphenidate) — correct, but the typed string matters
/// too: carrying the alias out lets the search row echo what it matched and
/// lets a staged dose record the *product* the user actually named.
struct SubstanceMatch: Identifiable {
    let substance: Substance
    /// The catalog alias the query named, in its display casing ("Concerta",
    /// "Vyvanse"). `nil` when the query matched the canonical name, when it only
    /// matched loosely (contains/fuzzy — too weak a signal that the user meant
    /// *that* alias), or when the alias has no display form on record.
    let matchedAlias: String?
    var matchedLocalizedAlias: String?

    var id: String {
        substance.name.lowercased()
    }

    /// The display label may be localized while the matched alias keeps its product key.
    var displayName: String {
        guard let matchedAlias else { return substance.displayTitle }
        return matchedLocalizedAlias ?? LocalizedProductName.displayName(matchedAlias, for: substance.name)
    }

    /// The line under ``displayName`` — the shared row rule
    /// (``Substance/secondaryLine(under:matchedAlias:language:)``), so a brand
    /// row reads "Concerta" over "Methylphenidate".
    func secondaryLine(language: ContentLanguage = .current) -> String? {
        substance.secondaryLine(under: displayName, matchedAlias: matchedAlias, language: language)
    }

    /// The matched alias when it names one of the substance's branded products
    /// ("Concerta"), in the catalog's spelling — what opening this hit's detail
    /// page preselects. `nil` for any other alias (a synonym, a language name).
    var matchedBrand: String? {
        guard let matchedAlias, let uid = substance.substanceUID else { return nil }
        return SubstanceLibrary.brandProducts(forUID: uid)
            .first { $0.name.caseInsensitiveCompare(matchedAlias) == .orderedSame }?.name
    }
}

/// The user's own names for substances, as extra keys for the ranked search:
/// every custom substance and combination product by its name and its label,
/// and every relabel of a catalog substance by the label.
///
/// A name that belongs to a catalog row points at that row's id, so the hit is
/// the catalog substance and the overlay titles it. A custom with no catalog row
/// gets a negative id, which no catalog row uses, and carries its own
/// `Substance`. Built by ``SubstanceLibrary/personalSearchKeys(for:)``.
nonisolated struct PersonalSearchKeys: Sendable {
    /// Lowercased, trimmed name → id.
    var names: [String: Int64] = [:]
    /// The customs with no catalog row, by their negative ids.
    var substances: [Int64: Substance] = [:]

    static let empty = PersonalSearchKeys()
}

extension SubstanceStore {
    // MARK: - Search

    /// A typed or personal name as a search key. A capital "İ" lowercases to "i"
    /// plus a combining dot, which no catalog key carries, so the dot is dropped.
    nonisolated static func searchKey(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "i\u{307}", with: "i")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ranked search: exact name → alias → prefix → contains → fuzzy, keeping
    /// the matched alias on each hit.
    ///
    /// Resolves from the warm batch cache (no per-result SQL). Synchronous entry
    /// kept for tests and non-interactive callers; the interactive search field
    /// uses ``searchMatchesAsync(_:limit:)`` so the ranking never runs on the
    /// main thread.
    func searchMatches(_ query: String, limit: Int = 50, personal: PersonalSearchKeys = .empty) -> [SubstanceMatch] {
        Self.rankedSearch(
            query, nameIndex: nameIndex, aliasIndex: aliasIndex,
            aliasDisplayIndex: aliasDisplayIndex,
            idToSubstance: batchByIDIndex(), limit: limit, personal: personal,
            exactMatchOnlyAliases: aliasSearchMetadata().exactMatchOnlyKeys,
        )
    }

    /// Off-main ranked search: snapshot the (Sendable) indexes on the main actor,
    /// then rank + resolve on a background task. The keystroke handler awaits this
    /// instead of calling `searchMatches` directly, so neither the index scan /
    /// fuzzy pass nor result resolution stalls the keyboard. The snapshots are
    /// copy-on-write dictionaries, so handing them to the detached task is cheap.
    func searchMatchesAsync(_ query: String, limit: Int = 50, personal: PersonalSearchKeys = .empty) async -> [SubstanceMatch] {
        await ensureAllLoaded()
        let names = nameIndex
        let aliases = aliasIndex
        let aliasDisplay = aliasDisplayIndex
        let byID = batchByIDIndex()
        let exactOnly = aliasSearchMetadata().exactMatchOnlyKeys
        return await Task.detached(priority: .userInitiated) {
            Self.rankedSearch(
                query, nameIndex: names, aliasIndex: aliases,
                aliasDisplayIndex: aliasDisplay, idToSubstance: byID, limit: limit,
                personal: personal, exactMatchOnlyAliases: exactOnly,
            )
        }.value
    }

    /// Pure ranking over the index snapshots — runnable on any thread. Tiers run
    /// exact → prefix → contains → fuzzy, and each tier is sorted by a total order
    /// (shorter key first, then lexicographic) because the indexes are
    /// dictionaries, whose iteration order changes from launch to launch.
    ///
    /// `personal` names rank as names, through every tier, so a custom
    /// substance is found by the same prefix, substring or typo as a catalog
    /// one. A catalog name keeps its key when a personal name spells it too.
    nonisolated static func rankedSearch(
        _ query: String,
        nameIndex catalogNames: [String: Int64],
        aliasIndex: [String: Int64],
        aliasDisplayIndex: [String: String],
        idToSubstance catalogSubstances: [Int64: Substance],
        limit: Int,
        personal: PersonalSearchKeys = .empty,
        exactMatchOnlyAliases: Set<String> = [],
    ) -> [SubstanceMatch] {
        let q = searchKey(query)
        guard !q.isEmpty else { return [] }
        let kanaAlternatives = KanaQuery.alternatives(for: q)
        let nameIndex = personal.names.isEmpty
            ? catalogNames
            : catalogNames.merging(personal.names) { catalog, _ in catalog }
        let idToSubstance = personal.substances.isEmpty
            ? catalogSubstances
            : catalogSubstances.merging(personal.substances) { catalog, _ in catalog }
        let hangulStem = HangulQuery.stem(of: q)
        func startsWithQuery(_ key: String) -> Bool {
            if key.hasPrefix(q) || kanaAlternatives.contains(where: key.hasPrefix) { return true }
            guard let hangulStem else { return false }
            return HangulQuery.jamo(of: key)?.starts(with: hangulStem) ?? false
        }

        func containsQuery(_ key: String) -> Bool {
            key.contains(q) || kanaAlternatives.contains(where: { key.contains($0) })
        }

        // Keep localized product spellings inside ranked search. Quick Log gets
        // the existing catalog key or an explicitly listed oral product name.
        var productAliases: [String: (id: Int64, name: String, label: String)] = [:]
        if q.unicodeScalars.contains(where: KanaQuery.isKana) {
            for (brand, product) in LocalizedProductName.japanese {
                let key = searchKey(product.label)
                guard containsQuery(key), nameIndex[key] == nil,
                      let id = catalogNames[product.substanceKey], catalogNames[brand] == nil
                else { continue }
                if let owner = aliasIndex[brand] {
                    // Prefer the established key when the Japanese alias has
                    // the same owner. It may carry a form or a product curve.
                    guard owner == id, aliasIndex[key] == nil || aliasIndex[key] == id,
                          let name = aliasDisplayIndex[brand]
                    else { continue }
                    productAliases[key] = (id, name, product.label)
                } else if aliasIndex[key] == nil, catalogSubstances[id]?.defaultRoute == .oral,
                          let name = product.oralProductName {
                    productAliases[key] = (id, name, product.label)
                }
            }
        }

        var exactIDs: [Int64] = []
        var prefixIDs: [Int64] = []
        var containsIDs: [Int64] = []
        var seen = Set<Int64>()
        // id → the normalized alias the query named. Only exact and prefix hits
        // register: a *contains* match ("in" hitting "Ritalin") is no evidence the
        // user meant that alias, and titling a row from it would put words in
        // their mouth. Fuzzy never registers — it only scans `nameIndex`.
        var aliasHits: [Int64: String] = [:]

        /// Keep the shortest match per id, ties broken lexicographically.
        /// `aliasIndex` is a dictionary, so its iteration order is unspecified —
        /// without a total order here, "rital" could title a row "Ritalin SR" on
        /// one keystroke and "Ritalin LA" on the next. Shortest-wins also happens
        /// to be the intuitive answer ("rital" → "Ritalin").
        func noteAlias(_ key: String, _ id: Int64) {
            guard let existing = aliasHits[id] else { aliasHits[id] = key; return }
            if (key.count, key) < (existing.count, existing) { aliasHits[id] = key }
        }

        for key in [q] + kanaAlternatives {
            if let id = nameIndex[key] {
                exactIDs.append(id); seen.insert(id)
                break
            }
            if let id = aliasIndex[key] ?? productAliases[key]?.id {
                exactIDs.append(id); seen.insert(id); noteAlias(key, id)
                break
            }
        }
        func byKey(_ lhs: (key: String, id: Int64), _ rhs: (key: String, id: Int64)) -> Bool {
            (lhs.key.count, lhs.key) < (rhs.key.count, rhs.key)
        }
        var namePrefix: [(key: String, id: Int64)] = []
        var nameContains: [(key: String, id: Int64)] = []
        for (key, id) in nameIndex where !seen.contains(id) {
            if startsWithQuery(key) { namePrefix.append((key, id)) } else if containsQuery(key) { nameContains.append((key, id)) }
        }
        for hit in namePrefix.sorted(by: byKey) where seen.insert(hit.id).inserted {
            prefixIDs.append(hit.id)
        }
        for hit in nameContains.sorted(by: byKey) where seen.insert(hit.id).inserted {
            containsIDs.append(hit.id)
        }
        // Collect every alias-prefix candidate first, then claim by (length,
        // lexicographic), so both the ranking and the displayed alias are
        // deterministic and the shortest alias wins. Short ambiguous aliases
        // flagged `exact_match_only` match only in the exact tier above.
        for (key, id) in aliasIndex where !seen.contains(id) && !exactMatchOnlyAliases.contains(key) && startsWithQuery(key) {
            noteAlias(key, id)
        }
        for (key, product) in productAliases where !seen.contains(product.id) && startsWithQuery(key) {
            noteAlias(key, product.id)
        }
        for (id, _) in aliasHits.sorted(by: { ($0.value.count, $0.value) < ($1.value.count, $1.value) })
            where !seen.contains(id) {
            prefixIDs.append(id); seen.insert(id)
        }
        let aliasContains = aliasIndex.filter { !seen.contains($0.value) && !exactMatchOnlyAliases.contains($0.key) && containsQuery($0.key) }
            .map { (key: $0.key, id: $0.value) }
        let productContains = productAliases.map { (key: $0.key, id: $0.value.id) }
        for hit in (aliasContains + productContains).sorted(by: byKey) where seen.insert(hit.id).inserted {
            containsIDs.append(hit.id)
        }

        var ranked: [Int64] = exactIDs + prefixIDs + containsIDs
        if ranked.count > limit {
            ranked = Array(ranked.prefix(limit))
        }
        if ranked.count < limit, q.count >= 4 {
            let needed = limit - ranked.count
            ranked.append(contentsOf: fuzzyMatch(q, nameIndex: nameIndex, excluding: seen, limit: needed))
        }
        return ranked.prefix(limit).compactMap { id in
            guard let substance = idToSubstance[id] else { return nil }
            // Normalized → display casing via the catalog's own mapping rather
            // than re-deriving it: `alias_normalized` is the pipeline's
            // normalization (Greek-cap folding and all), which Swift's
            // `lowercased()` does not reproduce.
            let key = aliasHits[id]
            let alias = key.flatMap { productAliases[$0]?.name ?? aliasDisplayIndex[$0] }
            return SubstanceMatch(
                substance: substance, matchedAlias: alias,
                matchedLocalizedAlias: key.flatMap { productAliases[$0]?.label },
            )
        }
    }

    private nonisolated static func fuzzyMatch(_ query: String, nameIndex: [String: Int64], excluding seen: Set<Int64>, limit: Int) -> [Int64] {
        let maxDist = max(1, Int(Double(query.count) * 0.3))
        let queryChars = Array(query)
        var matches: [(id: Int64, distance: Int, key: String)] = []
        for (key, id) in nameIndex where !seen.contains(id) {
            // Distance is at least the length difference — skip most of the
            // catalog without touching the DP table (or allocating for it).
            guard abs(key.count - queryChars.count) <= maxDist else { continue }
            if let d = levenshtein(queryChars, Array(key), cap: maxDist) {
                matches.append((id, d, key))
            }
        }
        // Ties on distance break by (length, key) so the cut at `limit` is stable.
        return matches
            .sorted { ($0.distance, $0.key.count, $0.key) < ($1.distance, $1.key.count, $1.key) }
            .prefix(limit).map(\.id)
    }

    /// Capped Levenshtein: `nil` as soon as every cell of a DP row exceeds
    /// `cap`, since the distance can only grow from there — the common case
    /// for the ~1,700 non-matching names each fuzzy pass scans.
    private nonisolated static func levenshtein(_ a: [Character], _ b: [Character], cap: Int) -> Int? {
        if a.isEmpty { return b.count <= cap ? b.count : nil }
        if b.isEmpty { return a.count <= cap ? a.count : nil }
        var prev = Array(0 ... b.count)
        var curr = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            curr[0] = i
            var rowMin = curr[0]
            for j in 1 ... b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
                rowMin = min(rowMin, curr[j])
            }
            if rowMin > cap { return nil }
            swap(&prev, &curr)
        }
        return prev[b.count] <= cap ? prev[b.count] : nil
    }
}

/// Search the text as typed first, then try its full-width hiragana and
/// katakana equivalents. Keep voicing marks, so タ and ダ stay distinct.
nonisolated enum KanaQuery {
    static func alternatives(for query: String) -> [String] {
        guard query.unicodeScalars.contains(where: isKana) else { return [] }
        let fullWidth = query.precomposedStringWithCompatibilityMapping.lowercased()
        let hiragana = fullWidth.applyingTransform(.hiraganaToKatakana, reverse: true)
        let katakana = fullWidth.applyingTransform(.hiraganaToKatakana, reverse: false)
        var seen: Set = [query]
        return [fullWidth, hiragana, katakana].compactMap(\.self).filter { seen.insert($0).inserted }
    }

    static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040 ... 0x30FF, // Hiragana and Katakana
             0x31F0 ... 0x31FF, // Katakana Phonetic Extensions
             0xFF66 ... 0xFF9F: // Halfwidth Katakana
            true
        default:
            false
        }
    }
}

/// A Hangul query as the jamo a half-typed word shares with the finished one.
///
/// A Korean keyboard builds a syllable over several keystrokes, and a consonant
/// typed after a vowel sits as that syllable's final until the next vowel claims
/// it: 디펜히 passes through 디페, 디펜 and 디펞. Compared as `Character`s, each of
/// those ends in a different syllable from the word it is becoming. Decomposed to
/// jamo, with a trailing final consonant set aside, the typed text is a prefix of
/// that word.
nonisolated enum HangulQuery {
    /// The jamo to prefix-match, or `nil` when the query does not end in Hangul.
    static func stem(of query: String) -> [Unicode.Scalar]? {
        guard let last = query.unicodeScalars.last, isHangul(last) else { return nil }
        // Compatibility mapping, so a lone ㅎ waiting for its vowel becomes the
        // leading consonant it will be.
        var jamo = Array(query.decomposedStringWithCompatibilityMapping.unicodeScalars)
        if let tail = jamo.last, finalConsonants.contains(tail.value) { jamo.removeLast() }
        return jamo.isEmpty ? nil : jamo
    }

    /// `key` as jamo, or `nil` when it holds no Hangul and so cannot match a stem.
    static func jamo(of key: String) -> [Unicode.Scalar]? {
        guard key.unicodeScalars.contains(where: isHangul) else { return nil }
        return Array(key.decomposedStringWithCanonicalMapping.unicodeScalars)
    }

    private static let finalConsonants: ClosedRange<UInt32> = 0x11A8 ... 0x11FF

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100 ... 0x11FF, // Hangul Jamo
             0x3130 ... 0x318F, // Hangul Compatibility Jamo
             0xAC00 ... 0xD7AF: // Hangul Syllables
            true
        default:
            false
        }
    }
}
