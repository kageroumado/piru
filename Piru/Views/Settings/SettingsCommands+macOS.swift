import SwiftUI

/// The app menu's Settings… item (⌘,). It brings the journal window forward,
/// opening one when every window was closed, and shows the same Settings sheet
/// as the window's ••• menu.
struct SettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                MainWindow.bringForward(openWindow: openWindow)
                // An open sheet may hold an unsaved draft, so Settings waits for it to close.
                let navigator = AppNavigator.shared
                guard navigator.sheetStack.isEmpty else { return }
                navigator.present(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
            // The menu bar is outside the window the lock screen covers.
            .disabled(AppLockStore.shared.isLocked)
        }
    }
}
