import SwiftUI

/// The root of a tab the user pinned in Settings ▸ Tabs: the screen exactly as
/// it renders when pushed, plus the app's overflow menu — with every stock tab
/// hidden, that menu is the only way back to Settings.
///
/// A screen of the owner's own records (``PushRoute/keepsOwnRecords``) says so while a
/// linked profile shows, where it opens nothing.
struct PinnedTabRoot: View {
    let screen: PinnedScreen

    @Environment(\.profileDirectory) private var directory

    var body: some View {
        if screen.route.keepsOwnRecords, directory.showsLinkedProfile {
            ContentUnavailableView("Only in Your Journal", systemImage: "person.crop.circle")
                .skinBackdrop()
                .modifier(PinnedTabToolbar())
        } else if screen.ownsOverflowMenu {
            PushRouteView(route: screen.route)
                .environment(\.isTabRoot, true)
        } else {
            PushRouteView(route: screen.route)
                .modifier(PinnedTabToolbar())
        }
    }
}

extension EnvironmentValues {
    /// True for a pinned screen that is its tab's root, so one that builds its own bar can wear
    /// a tab's (``SwiftUICore/View/appNavigationBar(_:enabled:showsOverflow:menuExtras:)``).
    @Entry var isTabRoot = false
}

/// The profile switcher and the app's overflow menu, on a pinned tab whose screen has neither.
private struct PinnedTabToolbar: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar {
            ProfileToolbarItem()
            ToolbarItem(placement: .platformTopBarTrailing) {
                AppOverflowMenu()
            }
        }
    }
}
