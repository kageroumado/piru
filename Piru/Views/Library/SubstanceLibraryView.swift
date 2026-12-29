import SwiftData
import SwiftUI

struct SubstanceLibraryView: View {
    @Binding var searchText: String

    /// When embedded in the Search tab: drop the "Library" header + category
    /// browse, showing only recent substances (empty) or results (typed).
    var isSearchSurface = false

    @State private var search = SubstanceSearchModel()
    @State private var profileStore = UserProfileStore.shared

    var body: some View {
        Group {
            if searchText.isEmpty, !isSearchSurface {
                // Library tab browse: the bold family-card flow.
                LibraryBrowseView()
            } else {
                List {
                    if searchText.isEmpty {
                        RecentSubstancesSection()
                    } else {
                        // The search concern (results, help resources, and the
                        // favorites @Query) lives in its own child so the browse
                        // branch above never subscribes to favorites.
                        SubstanceSearchResultsList(searchText: searchText, searchResults: search.results)
                    }
                }
                .insetGroupedListStyle()
                .themedPage()
                // On the list, not a row inside it: the search runs once per query
                // or catalog-mode switch however the rows below are rebuilt.
                .task(id: "\(searchText)|\(profileStore.libraryMode.rawValue)") {
                    await search.update(for: searchText, mode: profileStore.libraryMode)
                }
            }
        }
        .appNavigationBar("Library", enabled: !isSearchSurface)
    }
}

// MARK: - Search Results

/// The typed query's matches, filled by the list's `.task(id:)`.
@Observable
@MainActor
final class SubstanceSearchModel {
    /// Each hit keeps the alias it matched, so a "Concerta" search titles its row
    /// "Concerta" and opens Methylphenidate with that brand selected.
    private(set) var results: [SubstanceMatch] = []

    /// Debounce, then rank + resolve OFF the main actor — the ranking scans the
    /// whole name/alias index and the resolution runs the heavy per-substance
    /// SQL for every result, so doing it inline stalls the keyboard on each
    /// keystroke. The caller's `.task(id:)` cancels the prior run when the text
    /// changes, so only the latest query resolves.
    func update(for searchText: String, mode: LibraryMode = UserProfileStore.shared.libraryMode) async {
        guard !searchText.isEmpty else {
            results = []
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found = await SubstanceLibrary.searchMatchesAsync(searchText, mode: mode)
        guard !Task.isCancelled else { return }
        results = found
    }
}

/// The Library/Search typed-query results: matched substances (with favorite
/// swipe + personal-name override) plus the crisis "help resources" section.
/// Owns the `favorites` @Query, the off-main search task, and the result state —
/// so the Library tab's browse flow doesn't subscribe to any of it.
private struct SubstanceSearchResultsList: View {
    let searchText: String
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FavoriteSubstance.createdAt, order: .reverse) private var favorites: [FavoriteSubstance]
    @State private var profileStore = UserProfileStore.shared
    let searchResults: [SubstanceMatch]

    var body: some View {
        // Built once per body so each row's swipe action reads a set rather than
        // scanning the query. A `.task` on the `Group` never runs on Android, which
        // left every label reading "Favorite".
        let favoriteNames = Set(favorites.map { $0.substance.lowercased() })
        Group {
            if isHelpSearch {
                helpResourcesSection
            }

            if searchResults.isEmpty, !isHelpSearch {
                if profileStore.libraryMode == .medical {
                    ContentUnavailableView {
                        Label("No Results", systemImage: "magnifyingglass")
                    } description: {
                        Text("No approved medicines or supplements match \"\(searchText)\".")
                    } actions: {
                        Button("Switch to Full Catalog") {
                            profileStore.setLibraryMode(.full)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    ContentUnavailableView(
                        "No Results",
                        systemImage: "magnifyingglass",
                        description: Text("No substances match \"\(searchText)\""),
                    )
                }
            } else if !searchResults.isEmpty {
                Section(String(inflecting: "^[\(searchResults.count) result](inflect: true)")) {
                    ForEach(searchResults) { match in
                        let substance = match.substance
                        RouteLink(PushRoute.substance(name: substance.name, brand: match.matchedBrand), disclosure: true) {
                            SubstanceRowView(
                                substance: substance,
                                matchedAlias: match.matchedAlias,
                                aliasSpelledOut: match.aliasSpelledOut,
                                isPersonalized: CustomSubstanceStore.shared.isPersonalized(substance.name),
                            )
                        }
                        .swipeActions(edge: .trailing) {
                            // A linked profile's favorites are the sharer's, which this device never changes.
                            if FavoriteService.changes(in: modelContext) {
                                let isFav = favoriteNames.contains(substance.name.lowercased())
                                Button {
                                    FavoriteService.toggle(substance: substance.name, substanceUID: substance.substanceUID, in: modelContext)
                                } label: {
                                    Label(isFav ? "Unfavorite" : "Favorite", systemImage: isFav ? "star.slash" : "star")
                                }
                                .tint(.yellow)
                            }
                        }
                        .listRowBackground(CardBackground())
                    }
                }
            }
        }
    }

    private var isHelpSearch: Bool {
        CrisisKeywords.matches(searchText)
    }

    // MARK: - Help Resources

    private var helpResourcesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                HStack(spacing: Spacing.xl) {
                    Image(systemName: "hand.raised.fill")
                        .font(.piru(.largeTitle))
                        .foregroundStyle(.blue)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Take a breath.")
                            .screenTitle()
                        Text("You don't have to do this alone. Help is one tap away.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("If you need help right now:")
                        .sectionLabel()
                        .accessibilityAddTraits(.isHeader)

                    ForEach(EmergencyServices.services(for: EmergencyServices.regionCode)) { service in
                        helpLink(service)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("While you wait or if you just need to calm down:")
                        .sectionLabel()
                        .accessibilityAddTraits(.isHeader)
                    Text("Breathe slowly: 4 seconds in, hold for 4, out for 4.")
                        .captionSecondary()
                    Text("Put your feet flat on the floor. Feel the ground beneath you.")
                        .captionSecondary()
                    Text("Name 5 things you can see. 4 you can touch. 3 you can hear.")
                        .captionSecondary()
                    Text("You are not alone. People care about you and help is available.")
                        .captionSecondary()
                }
            }
            .padding(.vertical, Spacing.md)
        }
    }

    @ViewBuilder
    private func helpLink(_ service: EmergencyServices.Service) -> some View {
        if let destination = URL(string: service.url) {
            Link(destination: destination) {
                HStack(spacing: Spacing.lg) {
                    Image(systemName: service.systemImage)
                        .foregroundStyle(service.tint)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(service.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(verbatim: service.detail)
                            .captionSecondary()
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

// MARK: - Recent (Search surface)

/// The Search surface's empty-query content: up to 10 most recently logged
/// substances, de-duplicated and resolved to their library entries.
///
/// Reads the dose log itself, so a commit re-evaluates this section alone:
/// read from ``SubstanceLibraryView``, it would re-render the whole tab on
/// every dose mutation.
private struct RecentSubstancesSection: View {
    @Environment(\.modelContext) private var modelContext

    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``); reading it subscribes this view to the revision.
    /// Never an unbounded `@Query` here: that re-fetches and re-sorts the
    /// whole log on the main actor when Search opens and after every save.
    private var recentEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }

    /// Resolved once per dose-history change instead of per body. The rows
    /// show name and category, so this is the batch-projection ``SubstanceLibrary/lookup(_:)``
    /// — never ``SubstanceLibrary/resolveFull(_:)``, which is ~21 SQL on the
    /// main actor per substance, a 250 ms hang when the Search tab opens.
    @State private var recentSubstances: [Substance] = []

    private var recentSignature: Int {
        var hasher = Hasher()
        // The 10 most-recent distinct substances are what we render; the newest
        // ~20 timestamps comfortably cover that window for change detection.
        for entry in recentEntries.prefix(20) {
            hasher.combine(entry.substance)
        }
        return hasher.finalize()
    }

    private func rebuildRecent() {
        var seen = Set<String>()
        var result: [Substance] = []
        for entry in recentEntries {
            let key = entry.substance.lowercased()
            if seen.insert(key).inserted, let substance = SubstanceLibrary.lookup(key) {
                result.append(substance)
                if result.count >= 10 { break }
            }
        }
        recentSubstances = result
    }

    var body: some View {
        content
            .task(id: recentSignature) {
                await SubstanceStore.shared.ensureAllLoaded()
                rebuildRecent()
            }
    }

    @ViewBuilder
    private var content: some View {
        if recentSubstances.isEmpty {
            ContentUnavailableView(
                "Search Substances",
                systemImage: "magnifyingglass",
                description: Text("Find any substance by name or alias."),
            )
        } else {
            Section("Recent") {
                ForEach(recentSubstances) { substance in
                    RouteLink(PushRoute.substance(name: substance.name), disclosure: true) {
                        SubstanceRowView(substance: substance, isPersonalized: CustomSubstanceStore.shared.isPersonalized(substance.name))
                    }
                    .listRowBackground(CardBackground())
                }
            }
        }
    }
}

// MARK: - Category Substance List

struct SubstanceCategoryListView: View {
    let title: LocalizedStringResource
    var category: SubstanceCategory?
    /// Clinical `medical_category` list (Medical Library mode); mutually exclusive
    /// with `category` and `tag`.
    var medicalCategory: String?
    /// Tag-backed list (the Library's Common card); mutually exclusive with
    /// `category` and `medicalCategory`. When all three are nil the view shows Favorites.
    var tag: String?
    @Query(sort: \FavoriteSubstance.createdAt, order: .reverse) private var favorites: [FavoriteSubstance]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    enum SortMode: String, CaseIterable { case popularity, name }
    @State private var sortMode: SortMode = .popularity

    /// Whether this list browses a class (category, medical category, or tag) versus
    /// Favorites — browse lists are sortable, Favorites keep the user's own order.
    private var isBrowse: Bool {
        category != nil || medicalCategory != nil || tag != nil
    }

    /// Resolved + sorted once per (category/medicalCategory/tag/sort/favorites) change,
    /// not per body: the sort is O(n log n) over a full category.
    @State private var sortedSubstances: [Substance] = []
    /// Favorite name set, cached so the per-row swipe action doesn't rebuild it.
    @State private var favoriteNames: Set<String> = []

    /// The inputs the resolved list depends on; drives the rebuild task.
    private var listSignature: Int {
        var hasher = Hasher()
        hasher.combine(category)
        hasher.combine(medicalCategory)
        hasher.combine(tag)
        hasher.combine(sortMode)
        // Favorites are this list's content when browsing neither category nor
        // tag, and always drive the swipe-action label set. Hash identities, not
        // just `count`, so a same-count swap (remove one, add another) still
        // rebuilds instead of leaving the favorites list / swipe labels stale.
        for favorite in favorites {
            hasher.combine(favorite.substance)
        }
        return hasher.finalize()
    }

    private func rebuildList() async {
        // The list itself is a warm-cache dict filter on the main actor; the
        // O(n log n) sort over a full category is the work, so it runs off-main
        // over the `Sendable` `[Substance]` and publishes the result back.
        let list: [Substance] = if let medicalCategory {
            SubstanceStore.shared.substances(inMedicalCategory: medicalCategory)
        } else if let tag {
            SubstanceLibrary.substances(taggedWith: tag)
        } else if let category {
            SubstanceLibrary.substances(in: category)
        } else {
            // Exact canonical lookup — alias fallback mis-resolves on polluted
            // aliases (e.g. "magnesium" is also an alias of Salicylic acid). The
            // rows show name and category, so the batch shell serves them; the
            // full resolve covers custom-only favorites the batch cache lacks.
            // Two favorites can resolve to one substance (two starred forms of
            // one drug), and the list keys rows by substance.
            favorites
                .compactMap { SubstanceLibrary.shell($0.substance) ?? SubstanceLibrary.resolveFull($0.substance) }
                .uniqued(by: \.id)
        }
        let favNames = Set(favorites.map { $0.substance.lowercased() })
        let mode = sortMode
        let browse = isBrowse

        // Category browse is sortable (popularity surfaces well-known substances
        // above obscure research chemicals); Favorites keep the user's own order.
        let sorted = browse ? await Self.sorted(list, by: mode) : list

        sortedSubstances = sorted
        favoriteNames = favNames
        classes = category.map { SubstanceStore.shared.classContexts(in: $0) } ?? []
    }

    @concurrent
    private nonisolated static func sorted(_ list: [Substance], by mode: SortMode) async -> [Substance] {
        // Each title once: `displayTitle` reads the language, name and Library Mode settings, which
        // a comparator would repeat n·log n times.
        let titled = list.map { (substance: $0, title: $0.displayTitle) }
        func titleOrder(_ lhs: (substance: Substance, title: String), _ rhs: (substance: Substance, title: String)) -> Bool {
            lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        switch mode {
        case .name:
            return titled.sorted(by: titleOrder).map(\.substance)
        case .popularity:
            return titled.sorted {
                $0.substance.popularity != $1.substance.popularity
                    ? $0.substance.popularity > $1.substance.popularity
                    : titleOrder($0, $1)
            }.map(\.substance)
        }
    }

    /// The class write-ups behind this family. Resolved once in the rebuild
    /// rather than per body — it is a DB read.
    @State private var classes: [SubstanceStore.ClassContextSummary] = []

    /// Where the card's link goes, and what it says it will do.
    ///
    /// A family with one group has no grouping to show — the list screen would
    /// be a single row standing between the reader and the only thing behind
    /// it. So the link skips it and names the group instead: "Afinils" and
    /// "Tropane alkaloids" tell you more than "1 group" does, in fewer words.
    private var classLink: (route: PushRoute, label: Text) {
        if classes.count == 1, let only = classes.first {
            // `verbatim`: the name is data, read from the research write-up.
            return (.drugClass(slug: only.slug), Text(verbatim: only.title))
        }
        return (
            .drugClassGroup(category ?? .other),
            Text("^[\(classes.count) group](inflect: true)"),
        )
    }

    var body: some View {
        List {
            // What this family IS, above the list of names — the question a
            // reader arriving at "Stimulant" actually has, and the one the list
            // cannot answer. Self-hiding for the categories that are a filing
            // convenience rather than a pharmacological family.
            if let medicalCategory, let summary = LibraryFamily.medicalCategorySummary(medicalCategory) {
                Section {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, Spacing.xxs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowBackground(CardBackground())
            } else if let category, let summary = category.classSummary {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                        if !classes.isEmpty {
                            // A Button that pushes, not a NavigationLink: inside
                            // a List row a link draws its own disclosure chevron
                            // at the row's trailing edge, so the card ended up
                            // with two arrows pointing at one destination.
                            Button {
                                navigator.openRecord(classLink.route, besideList: opensRecordsBesideList)
                            } label: {
                                HStack(spacing: Spacing.xs) {
                                    // The label says what is behind the tap and
                                    // how much of it.
                                    classLink.label
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(category.color)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, Spacing.xxs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowBackground(CardBackground())
            }

            ForEach(sortedSubstances) { substance in
                RouteLink(PushRoute.substance(name: substance.name), disclosure: true) {
                    // Pass the list's category so a mixed compound from another
                    // family (e.g. a balanced stimulant in Empathogens) shows a
                    // disambiguating class chip; pure members stay chip-free.
                    SubstanceRowView(
                        substance: substance,
                        contextCategory: category,
                        contextMedicalCategory: medicalCategory,
                        isPersonalized: CustomSubstanceStore.shared.isPersonalized(substance.name),
                    )
                }
                .swipeActions(edge: .trailing) {
                    // A linked profile's favorites are the sharer's, which this device never changes.
                    if FavoriteService.changes(in: modelContext) {
                        let isFav = favoriteNames.contains(substance.name.lowercased())
                        Button {
                            FavoriteService.toggle(substance: substance.name, substanceUID: substance.substanceUID, in: modelContext)
                        } label: {
                            Label(isFav ? "Unfavorite" : "Favorite", systemImage: isFav ? "star.slash" : "star")
                        }
                        .tint(.yellow)
                    }
                }
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .themedPage()
        .task(id: listSignature) {
            await SubstanceStore.shared.ensureAllLoaded()
            await rebuildList()
        }
        .navigationTitle(Text(title))
        .largeNavigationTitle()
        .toolbar {
            if isBrowse {
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $sortMode) {
                            Label("Popularity", systemImage: "chart.bar.fill").tag(SortMode.popularity)
                            Label("Name", systemImage: "textformat").tag(SortMode.name)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .accessibilityLabel(Text("Sort"))
                    }
                }
            }
        }
    }
}

// MARK: - Substance Row

struct SubstanceRowView: View {
    let substance: Substance
    /// The category whose list this row is in (nil for cross-category lists:
    /// search, recents, the Common tag). Drives the trailing class chip: in a
    /// single-category list the chip is hidden for rows that belong there, and
    /// SHOWN for a mixed compound surfacing from another family (e.g. a balanced
    /// stimulant like 3-MMC in Empathogens reads "Stimulant") — the color dot +
    /// label disambiguate why it's here.
    var contextCategory: SubstanceCategory?

    /// The clinical `medical_category` list this row is in (`nil` outside a
    /// single-medical-category browse list). Hides redundant chips inside a
    /// homogeneous medical category list.
    var contextMedicalCategory: String?

    /// The alias a search query named ("Concerta"), titling the row or riding
    /// beneath it by the shared ``SubstanceMatch`` title and secondary-line rule.
    var matchedAlias: String?
    /// Whether the query spelled ``matchedAlias`` out, which lets a synonym
    /// title the row (``SubstanceMatch/titleAlias``).
    var aliasSpelledOut = true

    /// Whether the user has renamed this substance (resolved by the parent
    /// list, which holds the `CustomSubstanceStore`). Injected as a plain value
    /// so the row holds no store reference — it stays value-comparable, SwiftUI
    /// skips it on an unrelated re-render, and fifty rows don't each subscribe
    /// to every custom-substance mutation.
    var isPersonalized = false

    private var usesMedicalFraming: Bool {
        contextMedicalCategory != nil || UserProfileStore.shared.libraryMode == .medical
    }

    /// Show the class chip in a cross-category list, or when this row's primary
    /// class differs from the list it's appearing in (a cross-listed mixed case).
    private var showsCategoryBadge: Bool {
        if let contextMedicalCategory {
            return substance.medicalCategory != contextMedicalCategory
        }
        return contextCategory == nil || substance.category != contextCategory
    }

    private var dotColor: Color {
        if usesMedicalFraming, substance.isApprovedMedicine,
           let medicalCategory = substance.medicalCategory, !medicalCategory.isEmpty {
            return LibraryFamily.medicalCategoryColor(medicalCategory)
        }
        return substance.category.color
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: Spacing.xl) {
            // Category-color accent — ties each row to the family palette and
            // adds a touch of color to an otherwise flat list.
            Circle()
                .fill(dotColor.gradient)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            let match = SubstanceMatch(substance: substance, matchedAlias: matchedAlias, aliasSpelledOut: aliasSpelledOut)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(match.displayName)
                    .font(.body.weight(.medium))
                    // `Color.primary`, never the hierarchical `.primary`: inside
                    // the search results' links that resolves to the accent tint.
                    .foregroundStyle(Color.primary)
                // When personalized, show the canonical name as the subtitle so
                // the user can tell what "joint" actually maps to. One line —
                // long alias lists shouldn't blow a row up to three lines.
                if let subtitle = isPersonalized ? substance.name : match.secondaryLine() {
                    Text(subtitle)
                        .captionSecondary()
                        .lineLimit(1)
                }
                // At accessibility sizes the badge sits under the name; beside
                // it the two split "Keta- / mine" against "Diss…".
                if dynamicTypeSize.isAccessibilitySize {
                    badge
                }
            }
            Spacer(minLength: 8)
            if !dynamicTypeSize.isAccessibilitySize {
                badge
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// A thin entry gets a "Limited data" badge — but only where the phrase can
    /// be true of the molecule (`mayReportLimitedData`), which is the same
    /// precedence the detail banner applies. No unit here: it is useless in a
    /// browse list.
    @ViewBuilder
    private var badge: some View {
        if substance.isStub, substance.displayClass.mayReportLimitedData {
            Text("Limited data")
                .font(.caption2)
                .textCase(CapsuleChipSize.compact.wordCase)
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 3)
                .background(.fill.tertiary, in: skinChipShape())
        } else if showsCategoryBadge {
            if usesMedicalFraming, substance.isApprovedMedicine,
               let medicalCategory = substance.medicalCategory, !medicalCategory.isEmpty {
                let backing = LibraryFamily.medicalCategoryBackingCategory(medicalCategory)
                let label = LibraryFamily.medicalCategoryChipLabel(medicalCategory)
                Text(label.text)
                    .capsuleChip(
                        text: backing.labelColor,
                        fill: LibraryFamily.medicalCategoryColor(medicalCategory),
                        label: label.preservesCase ? .name : .word,
                    )
            } else {
                Text(substance.category.displayName)
                    .capsuleChip(text: substance.category.labelColor, fill: substance.category.color)
            }
        }
    }
}

// MARK: - Substance Tag Flow

/// Renders a substance's class metadata tags as a wrapping row of small
/// capsule chips. Tags carry mechanism, chemical family, provenance, and
/// status — see ``Substance/tags`` for the vocabulary.
struct SubstanceTagFlow: View {
    let tags: [String]
    let accent: Color

    var body: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .capsuleChip(text: accent, fill: accent)
            }
        }
    }
}
