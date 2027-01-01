import Foundation

/// The catalog's search keys, with everything ranking reads from a key worked out once:
/// its punctuation-stripped form, its length, its digits, and the flags that keep an alias out of a
/// tier. ``SubstanceStore/rankedSearch(_:index:limit:personal:medicalOnly:)`` scans every key on
/// each keystroke, so none of this is derived there.
///
/// Built from the store's name and alias indexes and its batch projection, and held in
/// ``SubstanceStoreMemo`` until that projection is rebuilt.
nonisolated struct SubstanceSearchIndex: Sendable {
    /// How many other substances' names an affix must also appear in to count as a class name.
    static let sharedAffixSiblings = 4

    /// One search key and the substance it names.
    struct Key: Sendable {
        let key: String
        let id: Int64
        /// The key without punctuation or whitespace (``SubstanceStore/compactSearchKey(_:)``).
        let compact: String
        let length: Int
        let hasIntraWordPunctuation: Bool
        /// Whether the key is a short chemical code, where fuzzy matching would name another molecule.
        let isChemicalCode: Bool
        /// The key's ASCII digits in order.
        let digits: String
        /// The key with its kana folded by ``KanaQuery/looseKey(for:)``, or `nil` when it holds none.
        let looseKana: String?

        init(_ key: String, id: Int64) {
            self.key = key
            self.id = id
            compact = SubstanceStore.compactNormalized(key)
            length = key.count
            hasIntraWordPunctuation = SubstanceStore.hasIntraWordPunctuation(key)
            isChemicalCode = SubstanceStore.isChemicalCodeQuery(key)
            digits = SubstanceStore.digitSequence(key)
            looseKana = KanaQuery.looseKey(for: key)
        }
    }

    /// An alias key, with what decides which tiers it may match in.
    struct AliasKey: Sendable {
        let entry: Key
        /// A pharmacopeia reference standard ("caffeine impurity a"), never a suggestion.
        let isPharmacopeiaStandard: Bool
        /// Flagged `exact_match_only`: matches only when spelled out.
        let isExactMatchOnly: Bool
        /// Whether the key is a hyphen-bounded affix of its own substance's name ("nbome" on
        /// "2c-p-nbome").
        let isOwnNameAffix: Bool
        /// For an own-name affix, how many other catalog names carry it too, counted up to
        /// ``SubstanceSearchIndex/sharedAffixSiblings``.
        let catalogAffixSiblings: Int

        var key: String {
            entry.key
        }

        var id: Int64 {
            entry.id
        }
    }

    let nameIndex: [String: Int64]
    let aliasDisplayIndex: [String: String]
    let idToSubstance: [Int64: Substance]
    let names: [Key]
    let aliases: [AliasKey]
    /// Alias key → its position in ``aliases``.
    private let aliasPositions: [String: Int]

    init(
        nameIndex: [String: Int64],
        aliasIndex: [String: Int64],
        aliasDisplayIndex: [String: String],
        idToSubstance: [Int64: Substance],
        exactMatchOnlyAliases: Set<String>,
    ) {
        self.nameIndex = nameIndex
        self.aliasDisplayIndex = aliasDisplayIndex
        self.idToSubstance = idToSubstance
        names = nameIndex.map { Key($0.key, id: $0.value) }
        var ownNames: [Int64: String] = [:]
        var aliases: [AliasKey] = []
        aliases.reserveCapacity(aliasIndex.count)
        var positions: [String: Int] = [:]
        positions.reserveCapacity(aliasIndex.count)
        for (key, id) in aliasIndex {
            var isOwnNameAffix = false
            var siblings = 0
            if !key.isEmpty, let substance = idToSubstance[id] {
                let ownName: String
                if let held = ownNames[id] {
                    ownName = held
                } else {
                    ownName = SubstanceStore.searchKey(substance.name)
                    ownNames[id] = ownName
                }
                isOwnNameAffix = SubstanceStore.isHyphenBoundedAffix(key, in: ownName)
                if isOwnNameAffix {
                    for (nameKey, otherID) in nameIndex where otherID != id {
                        guard SubstanceStore.isHyphenBoundedAffix(key, in: nameKey) else { continue }
                        siblings += 1
                        if siblings >= Self.sharedAffixSiblings { break }
                    }
                }
            }
            positions[key] = aliases.count
            aliases.append(AliasKey(
                entry: Key(key, id: id),
                isPharmacopeiaStandard: SubstanceStore.isPharmacopeiaStandardAlias(key),
                isExactMatchOnly: exactMatchOnlyAliases.contains(key),
                isOwnNameAffix: isOwnNameAffix,
                catalogAffixSiblings: siblings,
            ))
        }
        self.aliases = aliases
        aliasPositions = positions
    }

    /// The alias spelled exactly `key`.
    func alias(_ key: String) -> AliasKey? {
        aliasPositions[key].map { aliases[$0] }
    }
}
