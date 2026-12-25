import SwiftUI

/// Shared `•••` overflow toolbar menu: optional per-screen `menuExtras`
/// followed by the always-present Help, then Skins/Settings. Used as a trailing
/// `ToolbarItem` on every tab root.
struct AppOverflowMenu<Extras: View>: View {
    @Environment(\.appNavigator) private var navigator
    @ViewBuilder var menuExtras: () -> Extras

    init(@ViewBuilder menuExtras: @escaping () -> Extras = { EmptyView() }) {
        self.menuExtras = menuExtras
    }

    var body: some View {
        Menu {
            menuExtras()
            // Trailing Sections keep the always-present app actions grouped
            // below any per-screen extras, with no dangling divider when
            // `menuExtras` is empty. Help stands alone above the two that
            // change the app.
            Section {
                Button { present(.help) } label: {
                    Label("Help", systemImage: "lifepreserver")
                }
            }
            Section {
                Button { present(.skins) } label: {
                    Label("Skins", systemImage: "paintbrush")
                }
                Button { present(.settings) } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        } label: {
            // A titled symbol label, so a vertical bar (iPhone Duo) keeps it
            // as a bar item of its own rather than hosting a bare image view.
            Label("More", systemImage: "ellipsis")
                .font(.sectionTitle)
        }
    }

    private func present(_ route: SheetRoute) {
        guard navigator.sheetStack.isEmpty else { return }
        navigator.present(route)
    }
}

extension View {
    /// The app's standard chrome for a tab root: a system navigation bar in
    /// inline-large style (non-collapsing bar, large-styled title that morphs
    /// to the small inline title on scroll), the soft top scroll-edge effect,
    /// and — unless `showsOverflow` is false because the screen builds its own
    /// toolbar — a trailing ``AppOverflowMenu``. Per-screen toolbar items are
    /// added by the caller with a regular `.toolbar { }`.
    ///
    /// `enabled` serves a view used both as a tab root (chrome on) and embedded
    /// in the Search surface (chrome off).
    @ViewBuilder
    func appNavigationBar(
        _ title: LocalizedStringKey,
        enabled: Bool = true,
        showsOverflow: Bool = true,
        @ViewBuilder menuExtras: @escaping () -> some View = { EmptyView() },
    ) -> some View {
        if enabled {
            navigationTitle(title)
                .toolbarTitleDisplayMode(.inlineLarge)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .toolbar {
                    if showsOverflow {
                        ProfileToolbarItem(leadingGap: true)
                        ToolbarItem(placement: .platformTopBarTrailing) {
                            AppOverflowMenu(menuExtras: menuExtras)
                        }
                    }
                }
        } else {
            self
        }
    }
}

#if os(iOS)
    extension ToolbarContent {
        /// Keeps an item that draws its own control in a vertical bar (iPhone Duo),
        /// which by default shows only symbol items and leaves custom views out.
        /// Only for a control that fits the bar's width.
        @ToolbarContentBuilder
        func fitsVerticalBar() -> some ToolbarContent {
            // `axisBehavior` exists only in the iOS 27.1 SDK; CI's older Xcode
            // compiles this without it.
            #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    axisBehavior(.verticalPreferred)
                } else {
                    self
                }
            #else
                self
            #endif
        }

        /// Keeps an item beside the title, out of a vertical bar (iPhone Duo). Left to itself the
        /// system puts a custom view beside the title at launch and moves it into the vertical bar
        /// once the screen is left and returned to, where it can push the screen's own controls
        /// into the overflow menu.
        @ToolbarContentBuilder
        func staysBesideTitle() -> some ToolbarContent {
            #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    axisBehavior(.horizontalOnly)
                } else {
                    self
                }
            #else
                self
            #endif
        }
    }
#endif
