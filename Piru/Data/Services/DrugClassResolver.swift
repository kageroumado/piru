import Foundation
import Synchronization

/// The interaction classes a substance name resolves to: a user's own classes for a custom
/// compound, then the catalog's class overrides, then its category's fallback class, each with
/// QT prolongation added where the evidence grades it. Memoized per typed name.
enum DrugClassResolver {
    /// Memoized drug-class lookups, keyed by the lowercased typed name. Filled on
    /// first lookup via ``SubstanceLibrary``, which applies the user's relabels and
    /// custom substances and resolves the category by source priority, so
    /// ``CustomSubstanceStore`` clears it on every reload and ``SubstanceStore``
    /// on every change of source order, through ``InteractionChecker/invalidateClassCache()``.
    /// A `Mutex` owns the dictionary, so it can only be touched
    /// inside `withLock` — safe from the parallel contexts this `nonisolated`
    /// static is called from (notably Swift Testing's concurrent tasks, where an
    /// unsynchronized static `Dictionary` mutation crashes with a spurious
    /// "index out of range").
    private static let cache = Mutex<[String: [DrugClass]]>([:])

    /// Drop every memoized class. Called whenever the custom-substance overlay
    /// changes, since a relabel or custom entry can change what a name resolves to,
    /// and whenever the source order does, since it can change the category a
    /// class falls back to.
    static func invalidate() {
        cache.withLock { $0.removeAll() }
    }

    /// Get drug classes for a substance name. Falls back to a `SubstanceLibrary`
    /// lookup (canonical name or alias) when no override names it; the result is
    /// memoized for subsequent calls. Misses are deliberately NOT memoized: a
    /// transient lookup failure (store not yet warm, or a startup race) must not
    /// permanently poison a substance's interactions.
    static func classes(for substanceName: String) -> [DrugClass] {
        let lower = substanceName.lowercased()
        if let cached = cache.withLock({ $0[lower] }) {
            return cached
        }

        let store = SubstanceStore.shared
        // User-authored interaction-class overrides take precedence over both
        // catalog overrides and the category fallback, so a custom compound
        // filed under Other or Supplement can still fire real class rules.
        let customStore = CustomSubstanceStore.shared
        if let custom = customStore.first(whereName: substanceName)
            ?? customStore.first(whereDisplayName: substanceName),
           !custom.interactionClasses.isEmpty {
            let resolved = appendingQTProlonging(to: custom.interactionClasses, substanceName: custom.name, store: store)
            cache.withLock { $0[lower] = resolved }
            return resolved
        }

        let overrides = store.interactionClasses()
        let base: [DrugClass]
        let canonical: String
        if let override = overrides[lower] {
            base = override
            canonical = substanceName
        } else if let substance = SubstanceLibrary.lookup(substanceName) {
            // Re-check under the canonical name. The overrides already cover every
            // catalog alias, but `SubstanceLibrary` also resolves a user's own
            // relabel — someone who renames Alprazolam to "my anxiety pill" would
            // otherwise fall through to the category.
            base = overrides[substance.name.lowercased()]
                ?? [categoryToDrugClass(substance.category)]
            canonical = substance.name
        } else {
            return []
        }

        let resolved = appendingQTProlonging(to: base, substanceName: canonical, store: store)
        cache.withLock { $0[lower] = resolved }
        return resolved
    }

    private static func appendingQTProlonging(
        to base: [DrugClass],
        substanceName: String,
        store: SubstanceStore,
    ) -> [DrugClass] {
        guard !base.contains(.qtProlonging),
              store.qtProlongingGrade(forNameOrAlias: substanceName) >= 2 else { return base }
        if base == [.other] {
            return [.qtProlonging]
        }
        return base + [.qtProlonging]
    }

    /// The interaction class a substance's category falls back to.
    ///
    /// `.other` is the default for a category `category_interaction_classes`
    /// does not name, and it participates in no rule — so an unmapped category
    /// makes every substance under it interaction-invisible. That default is in
    /// code because it is what "unmapped" *means*, not a judgment someone made.
    private static func categoryToDrugClass(_ category: SubstanceCategory) -> DrugClass {
        SubstanceStore.shared.categoryInteractionClasses()[category.rawValue] ?? .other
    }
}
