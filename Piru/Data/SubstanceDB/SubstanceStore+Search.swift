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
    /// Whether the query spelled ``matchedAlias`` out in full ("coffein"), as
    /// opposed to only beginning it ("coff").
    var aliasSpelledOut = true

    var id: String {
        substance.name.lowercased()
    }

    /// The alias that titles this hit: one the user spelled out, or a brand or
    /// form the query began ("rital" → "Ritalin"). A plain synonym the query
    /// only began ("coff" → "Coffein") is no word of theirs, so it gives way to
    /// the catalog title and rides in the line beneath. Also the product name a
    /// staged dose records.
    var titleAlias: String? {
        guard let matchedAlias else { return nil }
        if aliasSpelledOut || matchedBrand != nil { return matchedAlias }
        let namesAForm = SubstanceLibrary.releaseForm(for: matchedAlias) != nil
            || SubstanceLibrary.isomer(for: matchedAlias) != nil
            || SubstanceLibrary.saltForm(for: matchedAlias) != nil
        return namesAForm ? matchedAlias : nil
    }

    /// What to title this hit: the user's word when they named one, else the
    /// catalog's.
    var displayName: String {
        titleAlias ?? substance.displayTitle
    }

    /// The line under ``displayName`` — the shared row rule
    /// (``Substance/secondaryLine(under:matchedAlias:language:)``), so a brand
    /// row reads "Concerta" over "Methylphenidate", and "coff" reads "Coffein"
    /// under "Caffeine".
    func secondaryLine(language: ContentLanguage = .current) -> String? {
        substance.secondaryLine(under: displayName, matchedAlias: matchedAlias, language: language)
    }

    /// The matched alias when it names one of the substance's branded products
    /// ("Concerta"), in the catalog's spelling — what opening this hit's detail
    /// page preselects. `nil` for any other alias (a synonym, a language name).
    var matchedBrand: String? {
        SubstanceLibrary.catalogBrand(matchedAlias, substanceUID: substance.substanceUID)?.name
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

/// A typed query matched against the names a list already holds (logged doses,
/// the substances of a filter), by the rule catalog search uses for a name: a
/// case-insensitive substring, or the query with its punctuation dropped
/// against one word of the name, so "2cb" finds "2C-B" and "4acodmt" finds
/// "4-AcO-DMT".
nonisolated struct SubstanceNameQuery: Sendable {
    private let typed: String
    private let key: String
    private let compact: String

    init(_ text: String) {
        typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        key = SubstanceStore.searchKey(text)
        compact = SubstanceStore.compactSearchKey(text)
    }

    func matches(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains(typed)
            || SubstanceStore.compactWordContains(compact, in: SubstanceStore.searchKey(name), rawQuery: key)
    }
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

    /// Punctuation- and whitespace-stripped search key so hyphenless chemical
    /// queries ("2cg5", "5mapb", "4acodmt", "2cb") match hyphenated catalog
    /// names ("2C-G-5", "5-MAPB", "4-AcO-DMT", "2C-B").
    nonisolated static func compactSearchKey(_ text: String) -> String {
        compactNormalized(searchKey(text))
    }

    /// Strips punctuation and whitespace from an already-normalized key without
    /// allocating when every character is already alphanumeric.
    nonisolated static func compactNormalized(_ key: String) -> String {
        guard key.contains(where: { !$0.isLetter && !$0.isNumber }) else { return key }
        return String(key.filter { $0.isLetter || $0.isNumber })
    }

    /// True when `compactQ` matches a token-aligned prefix inside a single
    /// whitespace-separated word of `key` after stripping intra-word punctuation
    /// (hyphens, slashes). Never crosses spaces and never starts mid-word, so
    /// `"lsd"` never bridges `"methizol sd"` (`methizo[l sd]`) and `"thc"` never
    /// bridges `"strength cherry"`, while `"2cb"` still matches `"bk-2c-b"` and
    /// `"acodmt"` still matches `"4-aco-dmt"`.
    nonisolated static func compactWordContains(_ compactQ: String, in key: String, rawQuery: String) -> Bool {
        compactWordContains(
            compactQ, in: key, rawQuery: rawQuery, keyHasIntraWordPunctuation: hasIntraWordPunctuation(key),
        )
    }

    /// Whether `key` holds punctuation inside a word ("4-aco-dmt"), which
    /// ``compactWordContains(_:in:rawQuery:)`` has to step over.
    nonisolated static func hasIntraWordPunctuation(_ key: String) -> Bool {
        key.contains { !$0.isLetter && !$0.isNumber && !$0.isWhitespace }
    }

    /// ``compactWordContains(_:in:rawQuery:)`` with the key's
    /// ``hasIntraWordPunctuation(_:)`` already known.
    nonisolated static func compactWordContains(
        _ compactQ: String,
        in key: String,
        rawQuery: String,
        keyHasIntraWordPunctuation hasIntraWordPunctuation: Bool,
    ) -> Bool {
        guard compactQ.count >= 3 else { return false }
        // Fast path: when neither the query nor the key carries intra-word punctuation,
        // plain `key.contains(rawQuery)` already covers every within-word match.
        guard hasIntraWordPunctuation || rawQuery != compactQ else { return false }

        for word in key.split(whereSeparator: \.isWhitespace) {
            var atTokenStart = true
            var index = word.startIndex
            while index < word.endIndex {
                let ch = word[index]
                let isAlnum = ch.isLetter || ch.isNumber
                if isAlnum {
                    if atTokenStart {
                        var qIdx = compactQ.startIndex
                        var wIdx = index
                        while qIdx < compactQ.endIndex, wIdx < word.endIndex {
                            let wCh = word[wIdx]
                            if wCh.isLetter || wCh.isNumber {
                                if wCh != compactQ[qIdx] { break }
                                qIdx = compactQ.index(after: qIdx)
                            }
                            wIdx = word.index(after: wIdx)
                        }
                        if qIdx == compactQ.endIndex { return true }
                        atTokenStart = false
                    }
                } else {
                    atTokenStart = true
                }
                index = word.index(after: index)
            }
        }
        return false
    }

    /// Pharmacopeia chromatography reference standards (`"CAFFEINE IMPURITY A"`,
    /// `"CANDESARTAN CILEXETIL RELATED COMPOUND G"`) identify a different analyte
    /// as a calibration impurity of the named drug and must not appear as user-facing
    /// search suggestions.
    nonisolated static func isPharmacopeiaStandardAlias(_ normalizedKey: String) -> Bool {
        if normalizedKey.contains("related compound") { return true }
        if normalizedKey == "impurity"
            || normalizedKey.hasPrefix("impurity ")
            || normalizedKey.hasSuffix(" impurity")
            || normalizedKey.contains(" impurity ") {
            return true
        }
        return false
    }

    /// ASCII digits in order, so fuzzy matching never substitutes one numbered
    /// isomer or position for another (`2C-G-5` vs `2C-G-3`).
    nonisolated static func digitSequence(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.value >= 0x30 && $0.value <= 0x39 })
    }

    /// Short alphanumeric chemical designators (`2c-g-5`, `2cg5`, `2c-b`,
    /// `5-apb`, `4-ho-met`, `25i-nbome`, `jwh-018`) where a single-character
    /// edit names a different molecule. Longer spelled-out names with a locant
    /// (`5-hydroxytriptophan`) carry a 6+ letter word and keep typo tolerance.
    nonisolated static func isChemicalCodeQuery(_ query: String) -> Bool {
        guard query.unicodeScalars.contains(where: { $0.value >= 0x30 && $0.value <= 0x39 }) else {
            return false
        }
        var longestLetters = 0
        var current = 0
        for ch in query {
            if ch.isLetter {
                current += 1
                if current > longestLetters { longestLetters = current }
            } else {
                current = 0
            }
        }
        return longestLetters < 6
    }

    /// True when `key` is a hyphen-bounded chemical affix (`"nbome"` on `"2c-p-nbome"`) that at least
    /// four names of other substances also carry: a class-level affix that must not hijack
    /// exact-alias matching or title one member with the bare class name. The catalog's part of the
    /// count is held on the alias (``SubstanceSearchIndex/AliasKey``); a personal name the catalog
    /// lacks counts too.
    private nonisolated static func isSharedChemicalAffix(
        _ alias: SubstanceSearchIndex.AliasKey,
        personalNames: [String: Int64],
    ) -> Bool {
        guard alias.isOwnNameAffix else { return false }
        var siblings = alias.catalogAffixSiblings
        if siblings >= SubstanceSearchIndex.sharedAffixSiblings { return true }
        for (nameKey, otherID) in personalNames where otherID != alias.id {
            if isHyphenBoundedAffix(alias.key, in: nameKey) {
                siblings += 1
                if siblings >= SubstanceSearchIndex.sharedAffixSiblings { return true }
            }
        }
        return false
    }

    nonisolated static func isHyphenBoundedAffix(_ token: String, in name: String) -> Bool {
        guard name != token, name.count > token.count else { return false }
        return name.hasPrefix("\(token)-")
            || name.hasSuffix("-\(token)")
            || name.contains("-\(token)-")
    }

    /// The catalog's search keys, built once from the store's indexes and held until the batch
    /// cache it reads names from is rebuilt (see ``SubstanceStoreMemo``).
    func searchIndex() -> SubstanceSearchIndex {
        if let held = memo.searchIndex { return held }
        let index = SubstanceSearchIndex(
            nameIndex: nameIndex, aliasIndex: aliasIndex, aliasDisplayIndex: aliasDisplayIndex,
            idToSubstance: batchByIDIndex(), exactMatchOnlyAliases: aliasSearchMetadata().exactMatchOnlyKeys,
        )
        memo.searchIndex = index
        return index
    }

    /// ``searchIndex()`` built off the main actor the first time, ~30k keys. A caller that arrives
    /// while it builds awaits the same build.
    func searchIndexOffMain() async -> SubstanceSearchIndex {
        if let held = memo.searchIndex { return held }
        if let building = memo.searchIndexBuild { return await building.value }
        let names = nameIndex
        let aliases = aliasIndex
        let aliasDisplay = aliasDisplayIndex
        let byID = batchByIDIndex()
        let exactOnly = aliasSearchMetadata().exactMatchOnlyKeys
        let build = Task(name: "Build substance search index") {
            await Self.buildSearchIndex(
                nameIndex: names, aliasIndex: aliases, aliasDisplayIndex: aliasDisplay,
                idToSubstance: byID, exactMatchOnlyAliases: exactOnly,
            )
        }
        memo.searchIndexBuild = build
        let index = await build.value
        // A rebuild of the batch cache while this ran dropped the build; its result stays unheld.
        if memo.searchIndexBuild == build {
            memo.searchIndex = index
            memo.searchIndexBuild = nil
        }
        return index
    }

    @concurrent
    private nonisolated static func buildSearchIndex(
        nameIndex: [String: Int64],
        aliasIndex: [String: Int64],
        aliasDisplayIndex: [String: String],
        idToSubstance: [Int64: Substance],
        exactMatchOnlyAliases: Set<String>,
    ) async -> SubstanceSearchIndex {
        SubstanceSearchIndex(
            nameIndex: nameIndex, aliasIndex: aliasIndex, aliasDisplayIndex: aliasDisplayIndex,
            idToSubstance: idToSubstance, exactMatchOnlyAliases: exactMatchOnlyAliases,
        )
    }

    /// Ranked search: exact name → alias → prefix → contains → fuzzy, keeping
    /// the matched alias on each hit.
    ///
    /// Resolves from the warm batch cache (no per-result SQL). Synchronous entry
    /// kept for tests and non-interactive callers; the interactive search field
    /// uses ``searchMatchesAsync(_:limit:)`` so the ranking never runs on the
    /// main thread.
    func searchMatches(
        _ query: String,
        limit: Int = 50,
        personal: PersonalSearchKeys = .empty,
        medicalOnly: Bool = false,
    ) -> [SubstanceMatch] {
        Self.rankedSearch(query, index: searchIndex(), limit: limit, personal: personal, medicalOnly: medicalOnly)
    }

    /// Off-main ranked search over the held ``searchIndex()``. The keystroke
    /// handler awaits this instead of calling `searchMatches` directly, so
    /// neither the index scan / fuzzy pass nor result resolution stalls the
    /// keyboard, and a superseded keystroke's search stops with its task.
    func searchMatchesAsync(
        _ query: String,
        limit: Int = 50,
        personal: PersonalSearchKeys = .empty,
        medicalOnly: Bool = false,
    ) async -> [SubstanceMatch] {
        await ensureAllLoaded()
        let index = await searchIndexOffMain()
        return await offMain {
            Self.rankedSearch(query, index: index, limit: limit, personal: personal, medicalOnly: medicalOnly)
        }
    }

    /// ``rankedSearch(_:index:limit:personal:medicalOnly:)`` over indexes given as dictionaries, for
    /// a caller that holds no ``SubstanceSearchIndex``.
    nonisolated static func rankedSearch(
        _ query: String,
        nameIndex: [String: Int64],
        aliasIndex: [String: Int64],
        aliasDisplayIndex: [String: String],
        idToSubstance: [Int64: Substance],
        limit: Int,
        personal: PersonalSearchKeys = .empty,
        exactMatchOnlyAliases: Set<String> = [],
        medicalOnly: Bool = false,
    ) -> [SubstanceMatch] {
        rankedSearch(
            query,
            index: SubstanceSearchIndex(
                nameIndex: nameIndex, aliasIndex: aliasIndex, aliasDisplayIndex: aliasDisplayIndex,
                idToSubstance: idToSubstance, exactMatchOnlyAliases: exactMatchOnlyAliases,
            ),
            limit: limit, personal: personal, medicalOnly: medicalOnly,
        )
    }

    /// Pure ranking over a search index — runnable on any thread. Tiers run
    /// exact → prefix → contains → fuzzy, and each tier is sorted by a total order
    /// (shorter key first, then lexicographic) because the indexes are
    /// dictionaries, whose iteration order changes from launch to launch.
    ///
    /// `personal` names rank as names, through every tier, so a custom
    /// substance is found by the same prefix, substring or typo as a catalog
    /// one. A catalog name keeps its key when a personal name spells it too.
    ///
    /// A search whose task is cancelled stops between tiers and returns no
    /// matches: a newer keystroke has replaced it.
    nonisolated static func rankedSearch(
        _ query: String,
        index: SubstanceSearchIndex,
        limit: Int,
        personal: PersonalSearchKeys = .empty,
        medicalOnly: Bool = false,
    ) -> [SubstanceMatch] {
        let q = searchKey(query)
        guard !q.isEmpty else { return [] }
        let compactQ = compactNormalized(q)
        let compactQLength = compactQ.count
        let kanaAlternatives = KanaQuery.alternatives(for: q)
        // Personal names the catalog does not already spell, which rank beside the catalog's.
        let personalNames = personal.names.filter { index.nameIndex[$0.key] == nil }
        let names = personalNames.isEmpty
            ? index.names
            : index.names + personalNames.map { SubstanceSearchIndex.Key($0.key, id: $0.value) }
        func nameID(_ key: String) -> Int64? {
            index.nameIndex[key] ?? personalNames[key]
        }
        let idToSubstance = personal.substances.isEmpty
            ? index.idToSubstance
            : index.idToSubstance.merging(personal.substances) { catalog, _ in catalog }
        let personalIDs = Set(personal.names.values)
        func isAllowed(_ id: Int64) -> Bool {
            guard medicalOnly else { return true }
            if id < 0 || personalIDs.contains(id) { return true }
            return idToSubstance[id]?.isVisibleInMedicalSearch == true
        }
        let looseKana = KanaQuery.looseKey(for: q)
        let hangulStem = HangulQuery.stem(of: q)
        func startsWithQuery(_ entry: SubstanceSearchIndex.Key) -> Bool {
            if entry.key.hasPrefix(q) || kanaAlternatives.contains(where: entry.key.hasPrefix) { return true }
            if compactQLength >= 2, entry.compact.hasPrefix(compactQ) { return true }
            if let looseKana, entry.looseKana?.hasPrefix(looseKana) == true { return true }
            guard let hangulStem else { return false }
            return HangulQuery.jamo(of: entry.key)?.starts(with: hangulStem) ?? false
        }

        func containsQuery(_ entry: SubstanceSearchIndex.Key) -> Bool {
            if entry.key.contains(q) || kanaAlternatives.contains(where: { entry.key.contains($0) }) { return true }
            if let looseKana, entry.looseKana?.contains(looseKana) == true { return true }
            return compactWordContains(
                compactQ, in: entry.key, rawQuery: q, keyHasIntraWordPunctuation: entry.hasIntraWordPunctuation,
            )
        }

        func isSharedAffix(_ alias: SubstanceSearchIndex.AliasKey) -> Bool {
            isSharedChemicalAffix(alias, personalNames: personalNames)
        }

        var exactIDs: [Int64] = []
        var prefixIDs: [Int64] = []
        var containsIDs: [Int64] = []
        var seen = Set<Int64>()
        // id → the normalized alias the query named. Only exact and prefix hits
        // register: a *contains* match ("in" hitting "Ritalin") is no evidence the
        // user meant that alias, and titling a row from it would put words in
        // their mouth. Fuzzy never registers — it only scans the names.
        var aliasHits: [Int64: String] = [:]
        // The ids whose alias the query spelled out (the exact tier).
        var spelledOutAliasIDs = Set<Int64>()

        /// Keep the shortest match per id, ties broken lexicographically.
        /// `aliasIndex` is a dictionary, so its iteration order is unspecified —
        /// without a total order here, "rital" could title a row "Ritalin SR" on
        /// one keystroke and "Ritalin LA" on the next. Shortest-wins also happens
        /// to be the intuitive answer ("rital" → "Ritalin").
        func noteAlias(_ key: String, _ id: Int64) {
            guard let existing = aliasHits[id] else { aliasHits[id] = key; return }
            if (key.count, key) < (existing.count, existing) { aliasHits[id] = key }
        }

        func byKey(_ lhs: SubstanceSearchIndex.Key, _ rhs: SubstanceSearchIndex.Key) -> Bool {
            (lhs.length, lhs.key) < (rhs.length, rhs.key)
        }

        for key in [q] + kanaAlternatives {
            if let id = nameID(key), isAllowed(id) {
                exactIDs.append(id); seen.insert(id)
                break
            }
        }
        if !compactQ.isEmpty {
            let compactNameExact = names
                .filter { !seen.contains($0.id) && isAllowed($0.id) && $0.compact == compactQ }
                .sorted(by: byKey)
            for hit in compactNameExact where seen.insert(hit.id).inserted {
                exactIDs.append(hit.id)
            }
        }
        if exactIDs.isEmpty {
            for key in [q] + kanaAlternatives {
                if let alias = index.alias(key), isAllowed(alias.id),
                   !alias.isPharmacopeiaStandard,
                   !isSharedAffix(alias) {
                    exactIDs.append(alias.id); seen.insert(alias.id); noteAlias(key, alias.id)
                    spelledOutAliasIDs.insert(alias.id)
                    break
                }
            }
        }
        if exactIDs.isEmpty, !compactQ.isEmpty {
            let compactAliasExact = index.aliases
                .filter {
                    !seen.contains($0.id)
                        && isAllowed($0.id)
                        && !$0.isPharmacopeiaStandard
                        && $0.entry.compact == compactQ
                        && !isSharedAffix($0)
                }
                .map(\.entry)
                .sorted(by: byKey)
            for hit in compactAliasExact where seen.insert(hit.id).inserted {
                exactIDs.append(hit.id)
                noteAlias(hit.key, hit.id)
                spelledOutAliasIDs.insert(hit.id)
            }
        }
        if Task.isCancelled { return [] }
        var namePrefix: [SubstanceSearchIndex.Key] = []
        var nameContains: [SubstanceSearchIndex.Key] = []
        for entry in names where !seen.contains(entry.id) && isAllowed(entry.id) {
            if startsWithQuery(entry) { namePrefix.append(entry) } else if containsQuery(entry) { nameContains.append(entry) }
        }
        for hit in namePrefix.sorted(by: byKey) where seen.insert(hit.id).inserted {
            prefixIDs.append(hit.id)
        }
        for hit in nameContains.sorted(by: byKey) where seen.insert(hit.id).inserted {
            containsIDs.append(hit.id)
        }
        if Task.isCancelled { return [] }
        // Collect every alias-prefix candidate first, then claim by (length,
        // lexicographic), so both the ranking and the displayed alias are
        // deterministic and the shortest alias wins. Short ambiguous aliases
        // flagged `exact_match_only` match only in the exact tier above.
        for alias in index.aliases
            where !seen.contains(alias.id) && isAllowed(alias.id) && !alias.isExactMatchOnly
            && !alias.isPharmacopeiaStandard && startsWithQuery(alias.entry) {
            guard !isSharedAffix(alias) else { continue }
            noteAlias(alias.key, alias.id)
        }
        for (id, _) in aliasHits.sorted(by: { ($0.value.count, $0.value) < ($1.value.count, $1.value) })
            where !seen.contains(id) {
            prefixIDs.append(id); seen.insert(id)
        }
        let aliasContains = index.aliases
            .filter {
                !seen.contains($0.id) && isAllowed($0.id) && !$0.isExactMatchOnly
                    && !$0.isPharmacopeiaStandard && containsQuery($0.entry)
            }
            .map(\.entry)
        for hit in aliasContains.sorted(by: byKey) where seen.insert(hit.id).inserted {
            containsIDs.append(hit.id)
        }

        var ranked: [Int64] = exactIDs + prefixIDs + containsIDs
        if ranked.count > limit {
            ranked = Array(ranked.prefix(limit))
        }
        if Task.isCancelled { return [] }
        if ranked.count < limit, q.count >= 4, !isChemicalCodeQuery(q) {
            let needed = limit - ranked.count
            ranked.append(contentsOf: fuzzyMatch(q, names: names, excluding: seen, isAllowed: isAllowed, limit: needed))
        }
        return ranked.prefix(limit).compactMap { id in
            guard let substance = idToSubstance[id] else { return nil }
            // Normalized → display casing via the catalog's own mapping rather
            // than re-deriving it: `alias_normalized` is the pipeline's
            // normalization (Greek-cap folding and all), which Swift's
            // `lowercased()` does not reproduce.
            let alias = aliasHits[id].flatMap { index.aliasDisplayIndex[$0] }
            return SubstanceMatch(substance: substance, matchedAlias: alias, aliasSpelledOut: spelledOutAliasIDs.contains(id))
        }
    }

    private nonisolated static func fuzzyMatch(
        _ query: String,
        names: [SubstanceSearchIndex.Key],
        excluding seen: Set<Int64>,
        isAllowed: (Int64) -> Bool,
        limit: Int,
    ) -> [Int64] {
        let maxDist = max(1, Int(Double(query.count) * 0.3))
        let queryChars = Array(query)
        let queryDigits = digitSequence(query)
        var matches: [(id: Int64, distance: Int, length: Int, key: String)] = []
        for entry in names where !seen.contains(entry.id) && isAllowed(entry.id) {
            guard !entry.isChemicalCode, entry.digits == queryDigits else { continue }
            // Distance is at least the length difference — skip most of the
            // catalog without touching the DP table (or allocating for it).
            guard abs(entry.length - queryChars.count) <= maxDist else { continue }
            if let d = levenshtein(queryChars, Array(entry.key), cap: maxDist) {
                matches.append((entry.id, d, entry.length, entry.key))
            }
        }
        // Ties on distance break by (length, key) so the cut at `limit` is stable.
        return matches
            .sorted { ($0.distance, $0.length, $0.key) < ($1.distance, $1.length, $1.key) }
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
/// katakana equivalents. Uses pure Unicode scalar math so hiragana↔katakana
/// and halfwidth↔fullwidth folding match identically on Apple platforms and
/// Android ICU. Keeps voicing marks, so タ and ダ stay distinct. A small kana typed
/// full size (ボルズイ for ボルズィ) matches in the prefix and contains tiers.
nonisolated enum KanaQuery {
    static func alternatives(for query: String) -> [String] {
        guard query.unicodeScalars.contains(where: isKana) else { return [] }
        let fullWidth = normalizeFullWidth(query)
        let hiragana = convert(fullWidth, toKatakana: false)
        let katakana = convert(fullWidth, toKatakana: true)
        var seen: Set = [query]
        return [fullWidth, hiragana, katakana].filter { seen.insert($0).inserted }
    }

    /// `text` as full-width katakana with every small kana full size, or `nil`
    /// when it holds no kana.
    static func looseKey(for text: String) -> String? {
        guard text.unicodeScalars.contains(where: isKana) else { return nil }
        var view = String.UnicodeScalarView()
        for scalar in convert(normalizeFullWidth(text), toKatakana: true).unicodeScalars {
            view.append(fullSize(scalar))
        }
        return String(view)
    }

    private static func fullSize(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        // ァィゥェォ, ッ, ャュョ, ヮ: each full-size kana follows its small one.
        case 0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, 0x30C3, 0x30E3, 0x30E5, 0x30E7, 0x30EE:
            Unicode.Scalar(scalar.value + 1) ?? scalar
        default:
            scalar
        }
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

    /// Halfwidth katakana (`U+FF66...U+FF9D`) mapped to fullwidth katakana.
    private static let halfwidthTable: [UInt32] = [
        0x30F2, // ｦ -> ヲ
        0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, // ｧｨｩｪｫ -> ァィゥェォ
        0x30E3, 0x30E5, 0x30E7, // ｬｭｮ -> ャュョ
        0x30C3, // ｯ -> ッ
        0x30FC, // ｰ -> ー
        0x30A2, 0x30A4, 0x30A6, 0x30A8, 0x30AA, // ｱｲｳｴｵ -> アイウエオ
        0x30AB, 0x30AD, 0x30AF, 0x30B1, 0x30B3, // ｶｷｸｹｺ -> カキクケコ
        0x30B5, 0x30B7, 0x30B9, 0x30BB, 0x30BD, // ｻｼｽｾｿ -> サシスセソ
        0x30BF, 0x30C1, 0x30C4, 0x30C6, 0x30C8, // ﾀﾁﾂﾃﾄ -> タチツテト
        0x30CA, 0x30CB, 0x30CC, 0x30CD, 0x30CE, // ﾅﾆﾇﾈﾉ -> ナニヌネノ
        0x30CF, 0x30D2, 0x30D5, 0x30D8, 0x30DB, // ﾊﾋﾌﾍﾎ -> ハヒフヘホ
        0x30DE, 0x30DF, 0x30E0, 0x30E1, 0x30E2, // ﾏﾐﾑﾒﾓ -> マミムメモ
        0x30E4, 0x30E6, 0x30E8, // ﾔﾕﾖ -> ヤユヨ
        0x30E9, 0x30EA, 0x30EB, 0x30EC, 0x30ED, // ﾗﾘﾙﾚﾛ -> ラリルレロ
        0x30EF, // ﾜ -> ワ
        0x30F3, // ﾝ -> ン
    ]

    /// Expands halfwidth katakana to fullwidth and folds combining dakuten /
    /// handakuten (`U+FF9E`, `U+FF9F`, `U+3099`, `U+309A`) into precomposed kana.
    private static func normalizeFullWidth(_ text: String) -> String {
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)

        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value >= 0xFF66, value <= 0xFF9D {
                if let full = Unicode.Scalar(halfwidthTable[Int(value - 0xFF66)]) {
                    scalars.append(full)
                }
            } else if value == 0xFF9E || value == 0x3099 {
                if let prev = scalars.last, let voiced = applyDakuten(prev) {
                    scalars[scalars.count - 1] = voiced
                } else {
                    scalars.append(value == 0xFF9E ? Unicode.Scalar(0x309B)! : scalar)
                }
            } else if value == 0xFF9F || value == 0x309A {
                if let prev = scalars.last, let semiVoiced = applyHandakuten(prev) {
                    scalars[scalars.count - 1] = semiVoiced
                } else {
                    scalars.append(value == 0xFF9F ? Unicode.Scalar(0x309C)! : scalar)
                }
            } else {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func applyDakuten(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        // Hiragana か–こ, さ–そ, た–と, は–ほ (base unvoiced -> +1)
        case 0x304B, 0x304D, 0x304F, 0x3051, 0x3053,
             0x3055, 0x3057, 0x3059, 0x305B, 0x305D,
             0x305F, 0x3061, 0x3064, 0x3066, 0x3068,
             0x306F, 0x3072, 0x3075, 0x3078, 0x307B,
             0x309D:
            Unicode.Scalar(scalar.value + 1)
        case 0x3046: // う -> ゔ
            Unicode.Scalar(0x3094)
        // Katakana カ–コ, サ–ソ, タ–ト, ハ–ホ (base unvoiced -> +1)
        case 0x30AB, 0x30AD, 0x30AF, 0x30B1, 0x30B3,
             0x30B5, 0x30B7, 0x30B9, 0x30BB, 0x30BD,
             0x30BF, 0x30C1, 0x30C4, 0x30C6, 0x30C8,
             0x30CF, 0x30D2, 0x30D5, 0x30D8, 0x30DB,
             0x30FD:
            Unicode.Scalar(scalar.value + 1)
        case 0x30A6: Unicode.Scalar(0x30F4) // ウ -> ヴ
        case 0x30EF: Unicode.Scalar(0x30F7) // ワ -> ヷ
        case 0x30F0: Unicode.Scalar(0x30F8) // ヰ -> ヸ
        case 0x30F1: Unicode.Scalar(0x30F9) // ヱ -> ヹ
        case 0x30F2: Unicode.Scalar(0x30FA) // ヲ -> ヺ
        default: nil
        }
    }

    private static func applyHandakuten(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        // Hiragana は–ほ, Katakana ハ–ホ -> +2 (ぱ–ぽ, パ–ポ)
        case 0x306F, 0x3072, 0x3075, 0x3078, 0x307B,
             0x30CF, 0x30D2, 0x30D5, 0x30D8, 0x30DB:
            Unicode.Scalar(scalar.value + 2)
        default: nil
        }
    }

    private static func convert(_ text: String, toKatakana: Bool) -> String {
        var view = String.UnicodeScalarView()
        view.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if toKatakana {
                if (value >= 0x3041 && value <= 0x3096) || (value >= 0x309D && value <= 0x309E),
                   let mapped = Unicode.Scalar(value + 0x60) {
                    view.append(mapped)
                    continue
                }
            } else {
                if (value >= 0x30A1 && value <= 0x30F6) || (value >= 0x30FD && value <= 0x30FE),
                   let mapped = Unicode.Scalar(value - 0x60) {
                    view.append(mapped)
                    continue
                }
            }
            view.append(scalar)
        }
        return String(view)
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
