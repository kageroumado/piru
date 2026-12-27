import SwiftUI

/// The changes agents have waiting, as one row of the menu bar's popover that
/// opens them in Piru. It draws nothing while none wait.
struct AgentMenuBarPending: View {
    @Environment(\.openWindow) private var openWindow
    @State private var model = AgentSettingsModel()

    private enum Constants {
        /// A waiting change lapses after 15 minutes; the count drops it within this.
        static let refresh: TimeInterval = 30
    }

    /// Fill the popover's slot. Called once at launch.
    static func install() {
        MenuBarAgentSlots.shared.pendingAction = AnyView(AgentMenuBarPending())
    }

    var body: some View {
        AgentMenuBarConnect()
        TimelineView(.periodic(from: .now, by: Constants.refresh)) { _ in
            let count = model.pendingActions.count
            if count > 0 {
                Button(action: open) {
                    Label {
                        Text("^[\(count) agent change](inflect: true) waiting for approval")
                    } icon: {
                        Image(systemName: "tray.full")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("menuBar.agentsPending")
            }
        }
    }

    /// Piru's window forward, and the waiting changes over it once Piru is unlocked.
    private func open() {
        MainWindow.bringForward(openWindow: openWindow)
        AppLockStore.shared.openWhenUnlocked {
            AppNavigator.shared.present(.agentApprovals)
        }
    }
}
