import SwiftUI

/// The two datasets the Search tab can query. Surfaced as a native search-scope
/// segmented control so the user can search across everything from one place,
/// regardless of which tab they entered search from.
enum SearchTabScope: String, CaseIterable, Identifiable {
    // Order matters: `allCases` drives the segmented picker, and Journal-left /
    // Library-right mirrors the tab bar (Journal precedes Library there).
    case journal
    case library

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .library: "Library"
        case .journal: "Journal"
        }
    }

    var prompt: LocalizedStringKey {
        switch self {
        case .library: "Search substances"
        case .journal: "Search entries"
        }
    }

    var accessibilityPrompt: String {
        switch self {
        case .library: String(localized: "Search substances")
        case .journal: String(localized: "Search entries")
        }
    }
}

/// The Search tab. Declares the `.searchable` field and hands its content to
/// ``SearchSurface``, which reads `\.isSearching` to pick its phase.
///
/// `.searchable` is declared *here* (the parent) but `\.isSearching` is read in
/// the child `SearchSurface` — that split is required: a view reading
/// `\.isSearching` in the same body that declares `.searchable` always sees
/// `false`. Crucially we do **not** pass `isPresented:` — on a `role: .search`
/// tab that binding makes the system auto-focus the field on tab entry (you'd
/// never see the landing) and treat the cancel button as "leave the tab". Letting
/// the system own focus gives the Music behavior: enter → landing, tap field →
/// keyboard, cancel → back to the landing (staying on the tab).
struct SearchView: View {
    @Binding var scope: SearchTabScope
    @Binding var searchText: String

    var body: some View {
        SearchSurface(scope: $scope, searchText: $searchText)
            .alwaysVisibleSearch(text: $searchText, prompt: Text(scope.prompt))
            // The system's scope bar, shown under the field once it is focused —
            // the control Music uses for "Apple Music | Library".
            .searchScopes($scope, activation: .onSearchPresentation) {
                ForEach(SearchTabScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
        #if canImport(UIKit)
            .background(
                SearchBarAccessibilityConfigurator(
                    label: scope.accessibilityPrompt,
                    identifier: "search.tab.field",
                ),
            )
        #endif
    }
}

/// The Search tab's content, with three phases driven by `\.isSearching`:
///
/// - **landing** (field not focused): a browse screen (`SearchLandingView`) with
///   the large "Search" title and *no* keyboard.
/// - **focusedEmpty** (focused, nothing typed): recent activity
///   (`SearchActivityList`) above the keyboard.
/// - **typing**: results from the catalog or the journal, by the search scope.
///
/// The navbar *modifier* stays permanently mounted — only its visibility varies
/// per phase, so focus changes never flash chrome.
private struct SearchSurface: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.isSearching) private var isSearching
    @Binding var scope: SearchTabScope
    @Binding var searchText: String

    /// Captures `isSearching` before a NavigationLink push resets it to `false`.
    /// The path-change `onChange` fires *after* the push, at which point
    /// `isSearching` is already gone — reading the live value there would always
    /// see `.landing` and never record anything.
    @State private var wasSearching = false

    private enum Phase { case landing, focusedEmpty, typing }
    private var phase: Phase {
        guard isSearching else { return .landing }
        return searchText.isEmpty ? .focusedEmpty : .typing
    }

    var body: some View {
        content
            .scrollEdgeEffectStyle(.soft, for: .top)
            // Large "Search" title at rest; suppressed once focused (the
            // `enabled: false` branch returns the view untouched).
            .appNavigationBar("Search", enabled: phase == .landing)
            .onChange(of: isSearching) { _, searching in
                if searching {
                    wasSearching = true
                } else {
                    // Cancel and push-dismissal both land here. A push's path
                    // append arrives in the same transaction, so defer the
                    // reset one tick: the recording onChange still sees the
                    // flag for a real search push, while Cancel followed by
                    // browsing the landing grid records nothing.
                    Task { wasSearching = false }
                }
            }
            .onChange(of: navigator.path(for: .search)) { _, newPath in
                // `isSearching` too: beside the results, picking a second one keeps the
                // field focused, so no focus change re-arms `wasSearching`.
                guard isSearching || wasSearching, case let .substance(name, _) = newPath.last else { return }
                SearchHistoryStore.shared.record(name)
                wasSearching = false
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .landing:
            SearchLandingView()
        case .focusedEmpty:
            SearchActivityList()
        case .typing:
            switch scope {
            case .library:
                SubstanceLibraryView(searchText: $searchText, isSearchSurface: true)
            case .journal:
                EntryListView(
                    searchText: $searchText,
                    isSearchSurface: true,
                    onSwitchToLibrary: { scope = .library },
                )
            }
        }
    }
}
