import SwiftUI

/// The tab bar, its five navigation stacks, and the session bottom accessory.
///
/// A separate view with no stored inputs, so the root's re-runs on every sheet
/// present and dismiss (it observes `navigator.sheetStack` to drive them) skip
/// it. Its body reads only the selected tab and the tab layout. Everything that follows the
/// journal's path or the live session — the accessory's face, the first-run
/// tip, the "viewing the active day" check — is read inside
/// ``SessionAccessoryHost``, so a push, a pop or a session update re-renders
/// the accessory and never the tab tree behind it.
struct MainTabView: View {
    @Environment(\.appNavigator) private var navigator

    @State private var searchScope: SearchTabScope = .library
    @State private var searchText = ""
    @State private var librarySearchText = ""

    var body: some View {
        @Bindable var navigator = navigator
        let layout = TabLayoutStore.shared.layout
        return TabView(selection: $navigator.selectedTab) {
            ForEach(layout.tabs) { tab in
                Tab(value: tab) {
                    SplitNavigationView(tab: tab) {
                        TabRootView(
                            tab: tab,
                            searchText: $searchText,
                            librarySearchText: $librarySearchText,
                        )
                    }
                } label: {
                    Label {
                        TabLayoutStore.shared.label(for: tab)
                    } icon: {
                        Image(systemName: tab.systemImage)
                    }
                }
            }
            if layout.showsSearch {
                Tab(value: TabID.search, role: .search) {
                    SplitNavigationView(tab: .search) {
                        SearchView(
                            scope: $searchScope,
                            searchText: $searchText,
                        )
                    }
                } label: {
                    Label {
                        TabLayoutStore.shared.label(for: .search)
                    } icon: {
                        Image(systemName: TabID.search.systemImage)
                    }
                }
            }
        }
        // Apple-Music-style fold: scrolling down minimizes the tab bar and slides
        // the session accessory into its inline placement, which
        // `BottomAccessoryContent` adapts to.
        #if os(iOS)
            #if canImport(UIKit)
                .tabBarMinimizeBehavior(.onScrollDown)
            #endif
        #endif
            .withSessionAccessory()
        #if os(macOS)
            .tabViewStyle(.tabBarOnly)
            .macWindowActions()
        #endif
            .onChange(of: navigator.selectedTab) { oldValue, newValue in
                if newValue == .search {
                    // Seed the scope from where the user came from; Library is the
                    // natural default from Tools/Insights/Search itself.
                    searchScope = (oldValue == .journal) ? .journal : .library
                }
                searchText = ""
                librarySearchText = ""
            }
            // Settings ▸ Tabs and a backup restore both land here.
            .onChange(of: layout.visible) { _, visible in
                navigator.reconcile(visible: visible)
            }
    }
}

/// One tab's root screen: a stock tab's hub, or the screen the user pinned.
struct TabRootView: View {
    let tab: TabID
    @Binding var searchText: String
    @Binding var librarySearchText: String

    var body: some View {
        switch tab {
        case .stock(.journal): EntryListView(searchText: $searchText)
        case .stock(.library): SubstanceLibraryView(searchText: $librarySearchText)
        case .stock(.tools): ToolsView()
        case .stock(.insights): InsightsView()
        // Search is its own `role: .search` tab in the bar, never a slot here.
        case .stock(.search): EmptyView()
        case let .pinned(screen): PinnedTabRoot(screen: screen)
        }
    }
}
