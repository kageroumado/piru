import Observation

/// The funnel menu's three facets: tag, category, route. Within a facet the
/// values OR; across facets they AND. Substance and date are left out on
/// purpose: substance duplicates Search, and a chronological list scrolls to a
/// day through the calendar instead of filtering one out.
///
/// ``shared`` is the Journal's selection, read and written by the Journal and by
/// the Timeline screen it opens, so a filter set on one holds on the other. The
/// Search tab's journal keeps a private one: a search must find what the
/// Journal's filters hide.
///
/// Every profile switch clears ``shared`` (``StoreBinding``): a tag is a word
/// from the journal it was picked in, and the next journal must not show it.
@Observable
@MainActor
final class JournalFilters {
    static let shared = JournalFilters()

    var tags: Set<String> = []
    var categories: Set<SubstanceCategory> = []
    var routes: Set<RouteOfAdministration> = []

    var hasActiveFilters: Bool {
        !tags.isEmpty || !categories.isEmpty || !routes.isEmpty
    }

    /// A fingerprint of the whole selection, for a view that reacts to *any*
    /// filter change as one event.
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(tags)
        hasher.combine(categories)
        hasher.combine(routes)
        return hasher.finalize()
    }

    func clear() {
        tags = []
        categories = []
        routes = []
    }
}
