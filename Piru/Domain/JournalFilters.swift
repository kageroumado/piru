import Observation

/// The funnel menu's four facets: substance, category, tag, route. Within a
/// facet the values OR; across facets they AND. Date is left out on purpose:
/// a chronological list scrolls to a day through the calendar instead of
/// filtering one out.
///
/// ``shared`` is the Journal's selection, read and written by the Journal and by
/// the Timeline screen it opens, so a filter set on one holds on the other. The
/// Search tab's journal keeps a private one: a search must find what the
/// Journal's filters hide.
///
/// Every profile switch clears ``shared`` (``StoreBinding``): a tag or
/// substance is a pick from the journal it was opened in, and the next journal
/// must not show it.
@Observable
@MainActor
final class JournalFilters {
    static let shared = JournalFilters()

    var substances: Set<String> = []
    var tags: Set<String> = []
    var categories: Set<SubstanceCategory> = []
    var routes: Set<RouteOfAdministration> = []

    var hasActiveFilters: Bool {
        !substances.isEmpty || !tags.isEmpty || !categories.isEmpty || !routes.isEmpty
    }

    /// A fingerprint of the whole selection, for a view that reacts to *any*
    /// filter change as one event.
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(substances)
        hasher.combine(tags)
        hasher.combine(categories)
        hasher.combine(routes)
        return hasher.finalize()
    }

    func clear() {
        substances = []
        tags = []
        categories = []
        routes = []
    }
}
