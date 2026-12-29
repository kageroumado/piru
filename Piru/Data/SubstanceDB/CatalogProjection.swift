import Foundation

/// The whole catalog in its batch form, and the views ``SubstanceStore`` derives from it: the
/// name/alias and row-id indexes the journal and search resolve through, and the browse histograms
/// the Library cards count from.
///
/// Every view is built lazily on first use from the rows the caller hands it. ``publish(_:)``
/// replaces the rows and drops the indexes over the old ones; ``drop()`` empties everything, for a
/// source order or language that changed.
final class CatalogProjection {
    /// The published batch, `nil` until one is read.
    private(set) var rows: [Substance]?

    /// Name/alias (lowercased) → lightweight batch row.
    private var byName: [String: Substance]?
    /// Row id → lightweight batch row.
    private var byID: [Int64: Substance]?
    private var byCategory: [SubstanceCategory: [Substance]] = [:]
    private var nonEmptyCategoriesCache: [SubstanceCategory]?
    /// Browse-category histogram — every category (primary + curated
    /// `extraBrowseCategories`) a browse-surfacing substance lands in, with its
    /// count. Built in one bucketing sweep.
    private var categorySummaryCache: [SubstanceCategory: Int]?
    /// Browse-surfacing substance count per metadata tag.
    private var tagSummaryCache: [String: Int]?

    /// Publishes a newly read batch and drops the indexes built over the last one. The browse
    /// histograms are dropped only by ``drop()``, which every change of the rows' inputs runs first.
    func publish(_ rows: [Substance]) {
        self.rows = rows
        dropIndexes()
    }

    /// Drops the batch and every view of it.
    func drop() {
        rows = nil
        dropIndexes()
        byCategory.removeAll(keepingCapacity: true)
        nonEmptyCategoriesCache = nil
        categorySummaryCache = nil
        tagSummaryCache = nil
    }

    private func dropIndexes() {
        byName = nil
        byID = nil
    }

    /// The name/alias-keyed view over `rows`, built on first use. Canonical names win ties;
    /// an alias fills a gap only for the substance `identity`'s alias index names as its owner.
    func nameIndex(rows: () -> [Substance], identity: () -> SubstanceIdentityIndex) -> [String: Substance] {
        if let byName { return byName }
        let rows = rows()
        let identity = identity()
        var index: [String: Substance] = [:]
        index.reserveCapacity(rows.count * 2)
        for row in rows {
            // Canonical name wins ties; aliases only fill gaps so a shared alias
            // never shadows a real substance's own row.
            index[row.name.lowercased()] = row
            let rowID = identity.nameIndex[row.name.lowercased()]
            for alias in row.aliases {
                let key = alias.lowercased()
                // A key several substances claim belongs to the one `aliasIndex`
                // names, never to whichever claimant sorts first ("K" is Ketamine's,
                // though Clonazepam sorts ahead and also lists it).
                if let owner = identity.aliasIndex[key], owner != rowID { continue }
                if index[key] == nil { index[key] = row }
            }
        }
        byName = index
        return index
    }

    /// Row id → lightweight row, built once from ``nameIndex(rows:identity:)`` and the canonical
    /// name index.
    func idIndex(rows: () -> [Substance], identity: () -> SubstanceIdentityIndex) -> [Int64: Substance] {
        if let byID { return byID }
        let byName = nameIndex(rows: rows, identity: identity)
        let nameIndex = identity().nameIndex
        var map: [Int64: Substance] = [:]
        map.reserveCapacity(nameIndex.count)
        for (key, id) in nameIndex where map[id] == nil {
            if let substance = byName[key] { map[id] = substance }
        }
        byID = map
        return map
    }

    /// Count of browse-surfacing substances per category, primary and curated extras.
    func categorySummary(rows: () -> [Substance]) -> [SubstanceCategory: Int] {
        if let cached = categorySummaryCache { return cached }
        var counts: [SubstanceCategory: Int] = [:]
        for substance in rows() where substance.displayClass.surfacesInBrowse {
            counts[substance.category, default: 0] += 1
            for extra in substance.extraBrowseCategories where extra != substance.category {
                counts[extra, default: 0] += 1
            }
        }
        categorySummaryCache = counts
        return counts
    }

    /// Count of browse-surfacing substances per metadata tag.
    func tagSummary(rows: () -> [Substance]) -> [String: Int] {
        if let cached = tagSummaryCache { return cached }
        var counts: [String: Int] = [:]
        for substance in rows() where substance.displayClass.surfacesInBrowse {
            for tag in substance.tags {
                counts[tag, default: 0] += 1
            }
        }
        tagSummaryCache = counts
        return counts
    }

    /// The browse-surfacing substances whose primary or curated extra category is `category`.
    func substances(in category: SubstanceCategory, rows: () -> [Substance]) -> [Substance] {
        if let cached = byCategory[category] { return cached }
        // Non-recreational compounds (antibiotics, …) stay searchable for
        // medication tracking but are hidden from recreational category browse.
        // A substance lands here under its primary `category` OR any curated
        // `extraBrowseCategories` (intentional multi-class homes).
        let filtered = rows().filter {
            ($0.category == category || $0.extraBrowseCategories.contains(category))
                && $0.displayClass.surfacesInBrowse
        }
        byCategory[category] = filtered
        return filtered
    }

    /// The categories with at least one browsable substance, in `SubstanceCategory` order.
    func nonEmptyCategories(rows: () -> [Substance]) -> [SubstanceCategory] {
        if let cached = nonEmptyCategoriesCache { return cached }
        let summary = categorySummary(rows: rows)
        let result = SubstanceCategory.allCases.filter { (summary[$0] ?? 0) > 0 }
        nonEmptyCategoriesCache = result
        return result
    }
}
