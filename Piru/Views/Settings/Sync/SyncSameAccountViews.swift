import SwiftUI

/// "Your journal is on 2 other devices": that Turn On Sync joins the account's journal with no code.
struct SyncAccountDevicesLine: View {
    let count: Int

    var body: some View {
        Group {
            if count == 1 {
                Text("Your journal is on one other device.")
            } else {
                Text("Your journal is on \(count) other devices.")
            }
        }
        .multilineTextAlignment(.center)
    }
}

/// How long a device that joined the account's journal waits for a welcome before saying so and
/// offering a code. Views keep `SyncCoordinator.sameAccountSinceKey` in their own `@AppStorage`:
/// on Android a wrapper nested in a `DynamicProperty` is read but never observed.
enum SyncSameAccountWait {
    static let patience: TimeInterval = 30

    /// Run in `.task(id: since)`: answers `since` once 30 s have passed since that join, or 0
    /// when nothing is waiting or the task was cancelled first.
    static func waited(since: Double) async -> Double {
        guard since > 0 else { return 0 }
        let remaining = since + patience - Date().timeIntervalSince1970
        if remaining > 0 {
            try? await Task.sleep(for: .seconds(remaining))
        }
        return Task.isCancelled ? 0 : since
    }
}

/// Settings ▸ Sharing, on: that no other device has answered yet, with Join with a Code. Its
/// parent runs the wait: a `.task` here would sit on a view the `List` drops while it is empty.
struct SharingWaitingSection: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Section {
            Label {
                Text("Waiting for your other device. Open Piru there.")
            } icon: {
                Image(systemName: "hourglass")
            }
            Button {
                navigator.present(.syncJoin())
            } label: {
                Label("Join with a Code", systemImage: "keyboard")
            }
        }
        .listRowBackground(CardBackground())
    }
}
