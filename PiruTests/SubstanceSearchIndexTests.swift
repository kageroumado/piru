import Foundation
import Testing
@testable import Piru

/// The ranked search over a held ``SubstanceSearchIndex`` against the search it replaced, which
/// derived every key's compact form, flags and affix count on each call. The replaced search is kept
/// here, verbatim, as the oracle.
@Suite("Substance search index")
@MainActor
struct SubstanceSearchIndexTests {
    private struct Hit: Equatable {
        let name: String
        let alias: String?
        let spelledOut: Bool
    }

    private func hits(_ matches: [SubstanceMatch]) -> [Hit] {
        matches.map { Hit(name: $0.substance.name, alias: $0.matchedAlias, spelledOut: $0.aliasSpelledOut) }
    }

    /// Queries picked for a tier or a rule each: kana and hangul alternatives, compact and fuzzy
    /// spellings, chemical codes, affixes, the dotted capital I, padding, and the personal names.
    private static let pickedQueries = [
        "a", "me", "meth", "mdma", "2cb", "2c-b", "2cg5", "nbome", "k", "ket", "concerta", "rital",
        "coff", "coffein", "ibuprofn", "diazpam", "4acodmt", "lsd", "thc", "pcp", "ジアゼパム", "じあぜ",
        "ｼﾞｱｾﾞﾊﾟﾑ", "케타", "ㅋ", "氯胺", "xr", "adderall xr", "impurity", "5-meo", "alprazolam", "benzo",
        "zz", "1p-lsd", "25i", "jwh", "escitalopramm", "İbuprofen", "  Ketamine ", "my anxiety", "mine-",
    ]

    /// The catalog both searches run over, cut down from the bundled one.
    private struct Catalog {
        var nameIndex: [String: Int64] = [:]
        var aliasIndex: [String: Int64] = [:]
        var aliasDisplayIndex: [String: String] = [:]
        var byID: [Int64: Substance] = [:]
        var exactOnly: Set<String> = []
    }

    /// The five substances each picked query ranks first in the bundled catalog, so its ranking is
    /// still decided among the same rivals, and every 80th other one for breadth: about 7% of the
    /// keys. Both searches scan every key per query, about 300 ms a query over the whole catalog in
    /// an unoptimized test build.
    private func catalog(_ store: SubstanceStore) async -> Catalog {
        let full = await store.searchIndexOffMain()
        // Each of these scans the whole catalog, so they run across the cores.
        let ranked = await withTaskGroup(of: [SubstanceMatch].self) { group in
            for query in Self.pickedQueries {
                group.addTask { SubstanceStore.rankedSearch(query, index: full, limit: 5) }
            }
            var all: [SubstanceMatch] = []
            for await matches in group {
                all += matches
            }
            return all
        }
        var kept = Set(ranked.compactMap { store.substanceID(forNameOrAlias: $0.substance.name) })
        let ids = Set(store.nameIndex.values).sorted()
        kept.formUnion(stride(from: 0, to: ids.count, by: 80).map { ids[$0] })

        var catalog = Catalog()
        catalog.nameIndex = store.nameIndex.filter { kept.contains($0.value) }
        catalog.aliasIndex = store.aliasIndex.filter { kept.contains($0.value) }
        catalog.aliasDisplayIndex = store.aliasDisplayIndex.filter { catalog.aliasIndex[$0.key] != nil }
        catalog.byID = store.batchByIDIndex().filter { kept.contains($0.key) }
        catalog.exactOnly = store.aliasSearchMetadata().exactMatchOnlyKeys.filter { catalog.aliasIndex[$0] != nil }
        return catalog
    }

    /// The picked queries, then whole names, their prefixes and a typo-length cut, then aliases and
    /// their prefixes, sampled across the catalog.
    private func queries(_ catalog: Catalog) -> [String] {
        var queries = Self.pickedQueries
        let names = catalog.byID.values.map(\.name).sorted()
        for name in stride(from: 0, to: names.count, by: max(1, names.count / 10)).map({ names[$0] }) {
            queries.append(name)
            queries.append(String(name.prefix(3)))
            queries.append(String(name.prefix(5)))
            queries.append(String(name.dropLast()))
        }
        let aliases = catalog.aliasIndex.keys.sorted()
        for alias in stride(from: 0, to: aliases.count, by: max(1, aliases.count / 10)).map({ aliases[$0] }) {
            queries.append(alias)
            queries.append(String(alias.prefix(4)))
        }
        return queries
    }

    @Test
    func `The held index ranks every query as the search it replaced`() async {
        let store = SubstanceStore.shared
        await store.ensureAllLoaded()
        let catalog = await catalog(store)
        let index = SubstanceSearchIndex(
            nameIndex: catalog.nameIndex, aliasIndex: catalog.aliasIndex,
            aliasDisplayIndex: catalog.aliasDisplayIndex, idToSubstance: catalog.byID,
            exactMatchOnlyAliases: catalog.exactOnly,
        )
        let alprazolam = catalog.nameIndex["alprazolam"]
        #expect(alprazolam != nil)
        let custom = catalog.byID.values.first
        var personal = PersonalSearchKeys()
        personal.names = ["my anxiety pill": alprazolam ?? 1, "mine-nbome": -1, "two-nbome": -2, "ketamine": -3]
        if let custom {
            personal.substances = [-1: custom, -2: custom, -3: custom]
        }
        for (position, query) in queries(catalog).enumerated() {
            // The personal and Medical variants run on the picked queries, which lead the list.
            let variants = position < Self.pickedQueries.count
                ? [(PersonalSearchKeys.empty, false), (personal, false), (personal, true)]
                : [(PersonalSearchKeys.empty, false)]
            for (keys, medicalOnly) in variants {
                let held = SubstanceStore.rankedSearch(query, index: index, limit: 50, personal: keys, medicalOnly: medicalOnly)
                let replaced = LegacySearch.rankedSearch(
                    query, nameIndex: catalog.nameIndex, aliasIndex: catalog.aliasIndex,
                    aliasDisplayIndex: catalog.aliasDisplayIndex, idToSubstance: catalog.byID, limit: 50,
                    personal: keys, exactMatchOnlyAliases: catalog.exactOnly, medicalOnly: medicalOnly,
                )
                #expect(hits(held) == hits(replaced), "\(query) personal: \(!keys.names.isEmpty) medical: \(medicalOnly)")
            }
        }
    }

    @Test
    func `A shared affix is told apart with the personal names counted`() {
        func substance(_ name: String) -> Substance {
            Substance(name: name, aliases: [], category: .psychedelic, defaultRoute: .sublingual, routes: [], effects: [])
        }
        let names = ["2C-P-NBOMe", "25I-NBOMe", "25C-NBOMe"]
        var nameIndex: [String: Int64] = [:]
        var byID: [Int64: Substance] = [:]
        for (offset, name) in names.enumerated() {
            nameIndex[name.lowercased()] = Int64(offset + 1)
            byID[Int64(offset + 1)] = substance(name)
        }
        var personal = PersonalSearchKeys()
        personal.names = ["25b-nbome": -1, "25h-nbome": -2]
        personal.substances = [-1: substance("25B-NBOMe"), -2: substance("25H-NBOMe")]
        var titles: [String?] = []
        for query in ["nbome", "NBOMe", "nbo"] {
            for keys in [PersonalSearchKeys.empty, personal] {
                let held = SubstanceStore.rankedSearch(
                    query, nameIndex: nameIndex, aliasIndex: ["nbome": 1], aliasDisplayIndex: ["nbome": "NBOMe"],
                    idToSubstance: byID, limit: 20, personal: keys,
                )
                let replaced = LegacySearch.rankedSearch(
                    query, nameIndex: nameIndex, aliasIndex: ["nbome": 1], aliasDisplayIndex: ["nbome": "NBOMe"],
                    idToSubstance: byID, limit: 20, personal: keys,
                )
                #expect(hits(held) == hits(replaced), "\(query)")
                titles.append(held.first { $0.substance.name == "2C-P-NBOMe" }?.matchedAlias)
            }
        }
        // Two other catalog names leave the affix an alias; two personal names make it a class name.
        #expect(titles[0] == "NBOMe")
        #expect(titles[1] == nil)
    }
}

/// The ranked search as it was before ``SubstanceSearchIndex``: the oracle for the tests above.
private enum LegacySearch {
    static func isSharedChemicalAffix(
        _ aliasKey: String,
        forSubstanceID id: Int64,
        nameIndex: [String: Int64],
        idToSubstance: [Int64: Substance],
    ) -> Bool {
        guard !aliasKey.isEmpty, let substance = idToSubstance[id] else { return false }
        let ownName = SubstanceStore.searchKey(substance.name)
        guard SubstanceStore.isHyphenBoundedAffix(aliasKey, in: ownName) else { return false }
        var siblingCount = 0
        for (nameKey, otherID) in nameIndex where otherID != id {
            if SubstanceStore.isHyphenBoundedAffix(aliasKey, in: nameKey) {
                siblingCount += 1
                if siblingCount >= 4 { return true }
            }
        }
        return false
    }

    static func rankedSearch(
        _ query: String,
        nameIndex catalogNames: [String: Int64],
        aliasIndex: [String: Int64],
        aliasDisplayIndex: [String: String],
        idToSubstance catalogSubstances: [Int64: Substance],
        limit: Int,
        personal: PersonalSearchKeys = .empty,
        exactMatchOnlyAliases: Set<String> = [],
        medicalOnly: Bool = false,
    ) -> [SubstanceMatch] {
        let q = SubstanceStore.searchKey(query)
        guard !q.isEmpty else { return [] }
        let compactQ = SubstanceStore.compactNormalized(q)
        let kanaAlternatives = KanaQuery.alternatives(for: q)
        let nameIndex = personal.names.isEmpty
            ? catalogNames
            : catalogNames.merging(personal.names) { catalog, _ in catalog }
        let idToSubstance = personal.substances.isEmpty
            ? catalogSubstances
            : catalogSubstances.merging(personal.substances) { catalog, _ in catalog }
        let personalIDs = Set(personal.names.values)
        func isAllowed(_ id: Int64) -> Bool {
            guard medicalOnly else { return true }
            if id < 0 || personalIDs.contains(id) { return true }
            return idToSubstance[id]?.isVisibleInMedicalSearch == true
        }
        let hangulStem = HangulQuery.stem(of: q)
        func startsWithQuery(_ key: String) -> Bool {
            if key.hasPrefix(q) || kanaAlternatives.contains(where: key.hasPrefix) { return true }
            if compactQ.count >= 2, SubstanceStore.compactNormalized(key).hasPrefix(compactQ) { return true }
            guard let hangulStem else { return false }
            return HangulQuery.jamo(of: key)?.starts(with: hangulStem) ?? false
        }

        func containsQuery(_ key: String) -> Bool {
            if key.contains(q) || kanaAlternatives.contains(where: { key.contains($0) }) { return true }
            return SubstanceStore.compactWordContains(compactQ, in: key, rawQuery: q)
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

        func byKey(_ lhs: (key: String, id: Int64), _ rhs: (key: String, id: Int64)) -> Bool {
            (lhs.key.count, lhs.key) < (rhs.key.count, rhs.key)
        }

        for key in [q] + kanaAlternatives {
            if let id = nameIndex[key], isAllowed(id) {
                exactIDs.append(id); seen.insert(id)
                break
            }
        }
        if !compactQ.isEmpty {
            let compactNameExact = nameIndex
                .filter { !seen.contains($0.value) && isAllowed($0.value) && SubstanceStore.compactNormalized($0.key) == compactQ }
                .map { (key: $0.key, id: $0.value) }
                .sorted(by: byKey)
            for hit in compactNameExact where seen.insert(hit.id).inserted {
                exactIDs.append(hit.id)
            }
        }
        if exactIDs.isEmpty {
            for key in [q] + kanaAlternatives {
                if let id = aliasIndex[key], isAllowed(id),
                   !SubstanceStore.isPharmacopeiaStandardAlias(key),
                   !isSharedChemicalAffix(key, forSubstanceID: id, nameIndex: nameIndex, idToSubstance: idToSubstance) {
                    exactIDs.append(id); seen.insert(id); noteAlias(key, id)
                    spelledOutAliasIDs.insert(id)
                    break
                }
            }
        }
        if exactIDs.isEmpty, !compactQ.isEmpty {
            let compactAliasExact = aliasIndex
                .filter {
                    !seen.contains($0.value)
                        && isAllowed($0.value)
                        && !SubstanceStore.isPharmacopeiaStandardAlias($0.key)
                        && SubstanceStore.compactNormalized($0.key) == compactQ
                        && !isSharedChemicalAffix($0.key, forSubstanceID: $0.value, nameIndex: nameIndex, idToSubstance: idToSubstance)
                }
                .map { (key: $0.key, id: $0.value) }
                .sorted(by: byKey)
            for hit in compactAliasExact where seen.insert(hit.id).inserted {
                exactIDs.append(hit.id)
                noteAlias(hit.key, hit.id)
                spelledOutAliasIDs.insert(hit.id)
            }
        }
        if Task.isCancelled { return [] }
        var namePrefix: [(key: String, id: Int64)] = []
        var nameContains: [(key: String, id: Int64)] = []
        for (key, id) in nameIndex where !seen.contains(id) && isAllowed(id) {
            if startsWithQuery(key) { namePrefix.append((key, id)) } else if containsQuery(key) { nameContains.append((key, id)) }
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
        for (key, id) in aliasIndex where !seen.contains(id) && isAllowed(id) && !exactMatchOnlyAliases.contains(key) && !SubstanceStore.isPharmacopeiaStandardAlias(key) && startsWithQuery(key) {
            guard !isSharedChemicalAffix(key, forSubstanceID: id, nameIndex: nameIndex, idToSubstance: idToSubstance) else {
                continue
            }
            noteAlias(key, id)
        }
        for (id, _) in aliasHits.sorted(by: { ($0.value.count, $0.value) < ($1.value.count, $1.value) })
            where !seen.contains(id) {
            prefixIDs.append(id); seen.insert(id)
        }
        let aliasContains = aliasIndex.filter { !seen.contains($0.value) && isAllowed($0.value) && !exactMatchOnlyAliases.contains($0.key) && !SubstanceStore.isPharmacopeiaStandardAlias($0.key) && containsQuery($0.key) }
            .map { (key: $0.key, id: $0.value) }
        for hit in aliasContains.sorted(by: byKey) where seen.insert(hit.id).inserted {
            containsIDs.append(hit.id)
        }

        var ranked: [Int64] = exactIDs + prefixIDs + containsIDs
        if ranked.count > limit {
            ranked = Array(ranked.prefix(limit))
        }
        if Task.isCancelled { return [] }
        if ranked.count < limit, q.count >= 4, !SubstanceStore.isChemicalCodeQuery(q) {
            let needed = limit - ranked.count
            ranked.append(contentsOf: fuzzyMatch(q, nameIndex: nameIndex, excluding: seen, isAllowed: isAllowed, limit: needed))
        }
        return ranked.prefix(limit).compactMap { id in
            guard let substance = idToSubstance[id] else { return nil }
            // Normalized → display casing via the catalog's own mapping rather
            // than re-deriving it: `alias_normalized` is the pipeline's
            // normalization (Greek-cap folding and all), which Swift's
            // `lowercased()` does not reproduce.
            let alias = aliasHits[id].flatMap { aliasDisplayIndex[$0] }
            return SubstanceMatch(substance: substance, matchedAlias: alias, aliasSpelledOut: spelledOutAliasIDs.contains(id))
        }
    }

    static func fuzzyMatch(
        _ query: String,
        nameIndex: [String: Int64],
        excluding seen: Set<Int64>,
        isAllowed: (Int64) -> Bool,
        limit: Int,
    ) -> [Int64] {
        let maxDist = max(1, Int(Double(query.count) * 0.3))
        let queryChars = Array(query)
        let queryDigits = SubstanceStore.digitSequence(query)
        var matches: [(id: Int64, distance: Int, key: String)] = []
        for (key, id) in nameIndex where !seen.contains(id) && isAllowed(id) {
            guard !SubstanceStore.isChemicalCodeQuery(key), SubstanceStore.digitSequence(key) == queryDigits else { continue }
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
    static func levenshtein(_ a: [Character], _ b: [Character], cap: Int) -> Int? {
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
