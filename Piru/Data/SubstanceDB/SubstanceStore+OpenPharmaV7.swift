import Foundation
import GRDB
import Synchronization

/// Memoized Schema v7 catalog caches owned by ``SubstanceStore`` under a single
/// `@ObservationIgnored` reference so `SubstanceStore.swift` stays compact and
/// nonisolated readers (such as ``InteractionChecker``) can read mechanistic DDI
/// tables safely across threads.
final nonisolated class OpenPharmaV7Cache: Sendable {
    private struct State {
        var combinationProducts: [BundledCombinationProduct]?
        var combinationLookup: [String: BundledCombinationProduct]?
        var combinationSearch: [CombinationSearchEntry]?
        var mechanisticDDI: MechanisticDDITables?
        var commonMedicationsByCountry: [String: [CountryCommonMedication]]?
        var aliasMetadata: AliasSearchMetadata?
        var regulatoryBySubstanceID: [Int64: [SubstanceRegulatoryEntry]] = [:]
        var catalogDataDateLoaded = false
        var catalogDataDate: String?
        var travelCountries: [String]?
    }

    /// A combination product with its search keys normalized, which
    /// ``SubstanceStore/searchCombinationProductMatches(_:countryCode:limit:)`` scans per keystroke.
    nonisolated struct CombinationSearchEntry: Sendable {
        let product: BundledCombinationProduct
        /// The display name, canonical name and brand family, normalized and non-empty.
        let primaryKeys: [String]
        /// Each alias with its normalized spellings: the alias as written, then the catalog's
        /// normalization when it differs. Empty spellings are left out.
        let aliases: [(alias: BundledCombinationAlias, keys: [String])]

        init(_ product: BundledCombinationProduct) {
            self.product = product
            primaryKeys = [product.displayName, product.canonicalName, product.brandFamily]
                .compactMap(\.self)
                .map(SubstanceStore.searchKey)
                .filter { !$0.isEmpty }
            aliases = product.aliases.map { alias in
                let norm = SubstanceStore.searchKey(alias.alias)
                let keys = norm == alias.normalized ? [norm] : [norm, alias.normalized]
                return (alias, keys.filter { !$0.isEmpty })
            }
        }
    }

    private let lock = Mutex(State())

    func combinationProducts(loader: () -> [BundledCombinationProduct]) -> [BundledCombinationProduct] {
        if let cached = lock.withLock({ $0.combinationProducts }) { return cached }
        let loaded = loader()
        let search = loaded.map(CombinationSearchEntry.init)
        lock.withLock { state in
            state.combinationProducts = loaded
            state.combinationSearch = search
            var lookup: [String: BundledCombinationProduct] = [:]
            for product in loaded {
                let keys = [
                    product.canonicalName,
                    product.displayName,
                    product.slug,
                    product.brandFamily,
                ].compactMap(\.self)
                for raw in keys {
                    let norm = SubstanceStore.searchKey(raw)
                    if !norm.isEmpty, lookup[norm] == nil {
                        lookup[norm] = product
                    }
                }
                for alias in product.aliases {
                    let norm = SubstanceStore.searchKey(alias.alias)
                    if !norm.isEmpty, lookup[norm] == nil {
                        lookup[norm] = product
                    }
                    if !alias.normalized.isEmpty, lookup[alias.normalized] == nil {
                        lookup[alias.normalized] = product
                    }
                }
            }
            state.combinationLookup = lookup
        }
        return loaded
    }

    /// The combination products with their search keys, loaded with ``combinationProducts(loader:)``.
    func combinationSearchEntries(loader: () -> [BundledCombinationProduct]) -> [CombinationSearchEntry] {
        if let cached = lock.withLock({ $0.combinationSearch }) { return cached }
        _ = combinationProducts(loader: loader)
        return lock.withLock { $0.combinationSearch } ?? []
    }

    func combinationProduct(
        normalizedKey: String,
        loader: () -> [BundledCombinationProduct],
    ) -> BundledCombinationProduct? {
        if let lookup = lock.withLock({ $0.combinationLookup }) {
            return lookup[normalizedKey]
        }
        _ = combinationProducts(loader: loader)
        return lock.withLock { $0.combinationLookup?[normalizedKey] }
    }

    func mechanisticDDI(loader: () -> MechanisticDDITables) -> MechanisticDDITables {
        if let cached = lock.withLock({ $0.mechanisticDDI }) { return cached }
        let loaded = loader()
        lock.withLock { $0.mechanisticDDI = loaded }
        return loaded
    }

    func commonMedicationsByCountry(
        loader: () -> [String: [CountryCommonMedication]],
    ) -> [String: [CountryCommonMedication]] {
        if let cached = lock.withLock({ $0.commonMedicationsByCountry }) { return cached }
        let loaded = loader()
        lock.withLock { $0.commonMedicationsByCountry = loaded }
        return loaded
    }

    func aliasMetadata(loader: () -> AliasSearchMetadata) -> AliasSearchMetadata {
        if let cached = lock.withLock({ $0.aliasMetadata }) { return cached }
        let loaded = loader()
        lock.withLock { $0.aliasMetadata = loaded }
        return loaded
    }

    func regulatoryEntries(
        substanceID: Int64,
        loader: () -> [SubstanceRegulatoryEntry],
    ) -> [SubstanceRegulatoryEntry] {
        if let cached = lock.withLock({ $0.regulatoryBySubstanceID[substanceID] }) { return cached }
        let loaded = loader()
        lock.withLock { $0.regulatoryBySubstanceID[substanceID] = loaded }
        return loaded
    }

    func catalogDataDate(loader: () -> String?) -> String? {
        if let cached = lock.withLock({ $0.catalogDataDateLoaded ? ($0.catalogDataDate ?? "") : nil }) {
            return cached.isEmpty ? nil : cached
        }
        let loaded = loader()
        lock.withLock {
            $0.catalogDataDate = loaded
            $0.catalogDataDateLoaded = true
        }
        return loaded
    }

    func travelCountries(loader: () -> [String]) -> [String] {
        if let cached = lock.withLock({ $0.travelCountries }) { return cached }
        let loaded = loader()
        lock.withLock { $0.travelCountries = loaded }
        return loaded
    }

    func reset() {
        lock.withLock { $0 = State() }
    }
}

extension SubstanceStore {
    /// All bundled multi-ingredient combination products from `combination_products`.
    func combinationProducts() -> [BundledCombinationProduct] {
        v7Cache.combinationProducts {
            SubstanceReadModel.loadCombinationProducts(db: substancesDB)
        }
    }

    /// Resolve a bundled combination product by display name, canonical name,
    /// slug, brand family, or brand/localized alias (case- and punctuation-insensitive).
    func combinationProduct(named name: String) -> BundledCombinationProduct? {
        let key = Self.searchKey(name)
        guard !key.isEmpty else { return nil }
        return v7Cache.combinationProduct(normalizedKey: key) {
            SubstanceReadModel.loadCombinationProducts(db: substancesDB)
        }
    }

    /// A ranked combination-product search hit carrying whether the query
    /// matched the product's own title, brand family, or alias exactly (tier 0)
    /// vs a prefix or ingredient-substring match.
    nonisolated struct CombinationProductMatch: Sendable {
        let product: BundledCombinationProduct
        /// `0` = exact name/brand/alias match, `1` = prefix, `2` = contains.
        let tier: Int

        var isExact: Bool {
            tier == 0
        }
    }

    /// Search bundled combination products by name, brand family, or localized alias.
    /// Tiers run exact → prefix → contains, honoring `exact_match_only` on aliases
    /// and preferring fixed-strength quantified products and country-relevant brands.
    func searchCombinationProducts(
        _ query: String,
        countryCode: String? = Locale.current.region?.identifier,
        limit: Int = 6,
    ) -> [BundledCombinationProduct] {
        searchCombinationProductMatches(query, countryCode: countryCode, limit: limit).map(\.product)
    }

    func searchCombinationProductMatches(
        _ query: String,
        countryCode: String? = Locale.current.region?.identifier,
        limit: Int = 6,
    ) -> [CombinationProductMatch] {
        let q = Self.searchKey(query)
        guard !q.isEmpty, limit > 0 else { return [] }
        let region = countryCode?.uppercased()
        let kanaAlts = KanaQuery.alternatives(for: q)
        let entries = v7Cache.combinationSearchEntries {
            SubstanceReadModel.loadCombinationProducts(db: substancesDB)
        }

        func matchesExact(_ key: String) -> Bool {
            key == q || kanaAlts.contains(key)
        }

        func matchesPrefix(_ key: String) -> Bool {
            key.hasPrefix(q) || kanaAlts.contains(where: key.hasPrefix)
        }

        func matchesContains(_ key: String) -> Bool {
            key.contains(q) || kanaAlts.contains(where: { key.contains($0) })
        }

        var scored: [(tier: Int, countryHit: Bool, quantified: Bool, popularity: Double, product: BundledCombinationProduct)] = []
        for entry in entries {
            let product = entry.product
            var bestTier = Int.max
            var regionMatch = region.map { product.countryCodes.contains($0) } ?? false

            for key in entry.primaryKeys {
                if matchesExact(key) {
                    bestTier = min(bestTier, 0)
                } else if matchesPrefix(key) {
                    bestTier = min(bestTier, 1)
                } else if matchesContains(key) {
                    bestTier = min(bestTier, 2)
                }
            }

            for (alias, keys) in entry.aliases {
                for key in keys {
                    if matchesExact(key) {
                        bestTier = min(bestTier, 0)
                        if let region, alias.countryCodes.contains(region) { regionMatch = true }
                    } else if !alias.exactMatchOnly {
                        if matchesPrefix(key) {
                            bestTier = min(bestTier, 1)
                            if let region, alias.countryCodes.contains(region) { regionMatch = true }
                        } else if matchesContains(key) {
                            bestTier = min(bestTier, 2)
                            if let region, alias.countryCodes.contains(region) { regionMatch = true }
                        }
                    }
                }
            }

            guard bestTier < Int.max else { continue }
            scored.append((bestTier, regionMatch, product.isQuantified, product.popularity, product))
        }

        scored.sort { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.quantified != b.quantified { return a.quantified }
            if a.countryHit != b.countryHit { return a.countryHit }
            if a.popularity != b.popularity { return a.popularity > b.popularity }
            return a.product.preferredTitle.localizedCaseInsensitiveCompare(b.product.preferredTitle) == .orderedAscending
        }

        return Array(scored.prefix(limit).map { CombinationProductMatch(product: $0.product, tier: $0.tier) })
    }

    /// All four mechanistic Schema v7 DDI tables (`enzyme_transporter_roles`,
    /// `pd_risk_profiles`, `pd_interaction_rules`, `pair_interaction_overrides`).
    func mechanisticDDITables() -> MechanisticDDITables {
        v7Cache.mechanisticDDI {
            SubstanceReadModel.loadMechanisticDDITables(db: substancesDB)
        }
    }

    /// QTc-prolongation risk grade (`pd_risk_profiles.trait = 'qt_prolonging'`),
    /// `0` when absent (2 = possible/moderate, 3 = known/high risk).
    func qtProlongingGrade(forNameOrAlias nameOrAlias: String) -> Int {
        guard let sid = substanceID(forNameOrAlias: nameOrAlias) else { return 0 }
        return mechanisticDDITables().pdProfilesBySubstanceID[sid]?["qt_prolonging"] ?? 0
    }

    /// Top common medications for an ISO-3166 alpha-2 country code (`FR`, `GB`, …)
    /// from `common_medications_by_country`, ordered by `rank` ascending.
    func commonMedications(forCountry countryCode: String) -> [CountryCommonMedication] {
        let code = countryCode.uppercased()
        let map = v7Cache.commonMedicationsByCountry {
            SubstanceReadModel.loadCommonMedicationsByCountry(db: substancesDB)
        }
        return map[code] ?? []
    }

    /// Schema v7 alias search metadata (`exact_match_only`, `country_codes`, `rx_otc_status`).
    func aliasSearchMetadata() -> AliasSearchMetadata {
        v7Cache.aliasMetadata {
            SubstanceReadModel.loadAliasSearchMetadata(db: substancesDB)
        }
    }

    /// WHO ATC codes for a substance name or alias, primary first.
    func atcCodes(forSubstanceName name: String) -> [SubstanceATCEntry] {
        guard let sid = substanceID(forNameOrAlias: name) else { return [] }
        return (try? substancesDB.read { db in
            try SubstanceReadModel.atcCodes(db: db, substanceID: sid)
        }) ?? []
    }

    /// Per-country regulatory / Rx / OTC statuses for a substance name or alias, memoized.
    func regulatoryEntries(forSubstanceName name: String) -> [SubstanceRegulatoryEntry] {
        guard let sid = substanceID(forNameOrAlias: name) else { return [] }
        return v7Cache.regulatoryEntries(substanceID: sid) {
            (try? substancesDB.read { db in
                try SubstanceReadModel.regulatoryEntries(db: db, substanceID: sid)
            }) ?? []
        }
    }

    /// Country-specific regulatory / Rx / OTC status for `name` in `countryCode` (defaults to current region).
    func regulatoryEntry(
        forSubstanceName name: String,
        countryCode: String? = Locale.current.region?.identifier,
    ) -> SubstanceRegulatoryEntry? {
        guard let code = countryCode?.uppercased(), !code.isEmpty else { return nil }
        return regulatoryEntries(forSubstanceName: name).first { $0.countryCode == code }
    }

    /// ISO calendar date (`YYYY-MM-DD`) of the bundled database snapshot.
    var catalogDataDate: String? {
        v7Cache.catalogDataDate {
            try? substancesDB.read { db in
                SubstanceReadModel.catalogDataDate(db: db)
            }
        }
    }

    /// All two-letter ISO country codes represented in regional brands or regulatory data.
    func availableTravelCountries() -> [String] {
        v7Cache.travelCountries {
            SubstanceReadModel.availableTravelCountries(db: substancesDB)
        }
    }

    /// Look up one medication (by canonical name or brand/alias) across a home country
    /// and a destination country, returning active-ingredient metadata, both regulatory
    /// statuses, and the brands marketed in each country.
    func travelLookup(
        forSubstanceName nameOrAlias: String,
        homeCountry: String,
        destinationCountry: String,
    ) -> TravelMedicationLookupResult? {
        guard let sid = substanceID(forNameOrAlias: nameOrAlias) else { return nil }

        let homeCode = homeCountry.uppercased()
        let destCode = destinationCountry.uppercased()

        let fetched: (canonical: String, home: [RegionalBrandListing], dest: [RegionalBrandListing])? = try? substancesDB.read { db in
            guard let canonical = try String.fetchOne(
                db,
                sql: "SELECT canonical_name FROM substances WHERE id = ?",
                arguments: [sid],
            ) else { return nil }
            let home = try SubstanceReadModel.regionalBrands(
                db: db, substanceID: sid, canonicalName: canonical, countryCode: homeCode,
            )
            let dest = try SubstanceReadModel.regionalBrands(
                db: db, substanceID: sid, canonicalName: canonical, countryCode: destCode,
            )
            return (canonical, home, dest)
        }
        guard let fetched else { return nil }

        let canonical = fetched.canonical
        let substance = SubstanceLibrary.lookup(canonical)
        let regulatory = regulatoryEntries(forSubstanceName: canonical)
        let homeReg = regulatory.first { $0.countryCode == homeCode }
        let destReg = regulatory.first { $0.countryCode == destCode }

        return TravelMedicationLookupResult(
            substanceName: canonical,
            genericTitle: substance?.genericDisplayTitle ?? canonical,
            atcCode: substance?.atcPrimary ?? atcCodes(forSubstanceName: canonical).first?.code,
            homeCountryCode: homeCode,
            homeRegulatory: homeReg,
            homeBrands: fetched.home,
            destinationCountryCode: destCode,
            destinationRegulatory: destReg,
            destinationBrands: fetched.dest,
            dataDate: catalogDataDate,
        )
    }

    /// Approved medicines in the catalog (`substances.is_approved_medicine = 1`,
    /// excluding research-chemical-tagged rows), ready for Medical Library browse.
    func approvedMedicines() -> [Substance] {
        all.filter { $0.isApprovedMedicine && !$0.tags.contains("research-chemical") }
    }

    /// Approved medicines grouped by `medical_category` (e.g. "Anesthetic", "Cardiovascular").
    func medicalCategorySummary() -> [String: Int] {
        var counts: [String: Int] = [:]
        for substance in approvedMedicines() {
            if let medicalCategory = substance.medicalCategory, !medicalCategory.isEmpty {
                counts[medicalCategory, default: 0] += 1
            }
        }
        return counts
    }

    /// Approved medicines belonging to `medicalCategory`.
    func substances(inMedicalCategory medicalCategory: String) -> [Substance] {
        approvedMedicines().filter { $0.medicalCategory == medicalCategory }
    }
}
