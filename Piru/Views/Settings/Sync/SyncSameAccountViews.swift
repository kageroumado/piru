import SwiftUI

/// "Your journal is on 2 other devices": what turning the switch on joins with no code.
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

/// Your Devices, on: no other device has answered yet. Its parent runs the wait: a `.task` here
/// would sit on a view the `List` drops while it is empty.
struct SyncWaitingSection: View {
    var body: some View {
        Section {
            Label {
                Text("Waiting for your other device. Open Piru there.")
            } icon: {
                Image(systemName: "hourglass")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The offer at the top of Devices & Backup on a device that is not yet one of the journal's
/// while the owner's Apple Account has the journal on others: how many, and the button that adds
/// this one. A device with entries of its own is asked first whether the two journals merge.
/// ``YourDevicesLink``, on the same screen, loads the count.
struct SyncAccountOfferSection: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.enabledKey) private var isOn = false
    @State private var model = SyncDevicesModel.shared

    var body: some View {
        if directory.showsSyncedOwnerJournal, !isOn, model.accountDevices > 0 {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        SyncAccountDevicesLine(count: model.accountDevices)
                        Text("This device is signed in to the same Apple Account.")
                            .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "laptopcomputer.and.iphone")
                }
                Button {
                    Task(name: "Add this device to the account's journal") {
                        await model.turnOn()
                        if model.accountMerge != nil {
                            navigator.present(.syncAccountMerge)
                        }
                    }
                } label: {
                    HStack {
                        Text(ThisDevice.add)
                        if model.isBusy {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isBusy)
            }
            .listRowBackground(CardBackground())
        }
    }
}
