import SwiftUI

/// Devices & Backup ▸ Server: the server that passes the journal between the owner's devices
/// and to the people they share with, Piru's or one the owner runs, and the share server that
/// goes with it for public web links (``ShareServerSection``).
///
/// The server changes only from a clean start (``SyncCoordinator/serverChangeBlock()``), so a
/// journal is never half on one server and half on another; while something stands in the way
/// the screen says what, and the choices wait.
///
/// Shown only while ``isOffered(directory:)``: every way in passes through this view, so the
/// decoy journal, a local profile and a linked journal never see the owner's server.
struct SyncServerView: View {
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        if Self.isOffered(directory: directory) {
            SyncServerScreen()
        } else {
            List {}
                .themedPage()
                .navigationTitle("Server")
                .inlineNavigationTitle()
        }
    }

    /// Whether the server can be seen and changed: the owner's synced journal is on screen.
    static func isOffered(directory: ProfileDirectory) -> Bool {
        directory.showsSyncedOwnerJournal && SyncCoordinator.relayShips
    }
}

private struct SyncServerScreen: View {
    @State private var model = SyncServerModel()

    var body: some View {
        List {
            if let block = model.block {
                SyncServerBlockedSection(block: block)
            }
            SyncServerChoiceSection(model: model)
            if model.picksOwn {
                SyncServerAddressSection(model: model)
            }
            ShareServerSection(kept: model.kept)
        }
        .themedPage()
        .navigationTitle("Server")
        .inlineNavigationTitle()
        .task { await model.load() }
        .confirmationDialog(
            "Change the server?", isPresented: $model.isConfirming, titleVisibility: .visible, presenting: model.confirming,
        ) { pending in
            Button("Change Server", role: .destructive) { model.confirm(pending.choice) }
        } message: { _ in
            Text("This device disconnects from your other devices. Your entries stay on this device. To reconnect, choose the same server on your other devices and connect with a code.")
        }
        .sheet(item: $model.passcode, onDismiss: { model.passcodeClosed() }, content: { _ in
            PasscodeSetupView(purpose: .confirm) { _ in model.passcodeConfirmed() }
        })
    }
}

/// The row on Devices & Backup that opens ``SyncServerView``, valued by the server in use.
struct SyncServerLink: View {
    @State private var kept = SyncServerChoice.kept()

    var body: some View {
        NavigationLink {
            SyncServerView()
        } label: {
            LabeledContent {
                switch kept {
                case .choice(.piru): Text(verbatim: "Piru")
                case let .choice(.own(host)): Text(verbatim: host.name)
                case .lost: Text("Not Set")
                }
            } label: {
                Label("Server", systemImage: "server.rack")
            }
        }
        // Read again on the way back from the screen that changes it.
        .onAppear { kept = SyncServerChoice.kept() }
    }
}

// MARK: - Model

@Observable
final class SyncServerModel {
    private(set) var kept: SyncServerChoice.Kept
    private(set) var block: SyncCoordinator.ServerChangeBlock?
    /// Which of the two choices is marked: the saved one until the person taps the other.
    private(set) var picksOwn: Bool
    var address: String
    private(set) var isWorking = false
    private(set) var problem: Problem?
    /// The change the person is asked to confirm.
    private(set) var confirming: Pending?
    /// The change the passcode sheet is asked for, while App Lock is on.
    var passcode: Pending?
    @ObservationIgnored private var confirmed: SyncServerChoice?

    enum Problem: Equatable {
        case address(SyncServerChoice.AddressProblem)
        case check(SyncServerCheck.Failure, host: String)
        case notChanged
    }

    struct Pending: Identifiable {
        let choice: SyncServerChoice
        var id: String {
            choice.host.name
        }
    }

    init() {
        let kept = SyncServerChoice.kept()
        self.kept = kept
        picksOwn = kept != .choice(.piru)
        address = if case let .choice(.own(host)) = kept { host.name } else { "" }
    }

    /// The server saved on this device when it is the owner's own.
    var connected: RelayHost? {
        if case let .choice(.own(host)) = kept { host } else { nil }
    }

    var isBlocked: Bool {
        block != nil
    }

    func load() async {
        block = await SyncCoordinator.shared.serverChangeBlock()
    }

    /// The person tapped one of the two choices. Piru's is taken at once; their own waits for
    /// an address.
    func pick(own: Bool) {
        guard !isWorking, !isBlocked else { return }
        problem = nil
        picksOwn = own
        if !own, kept != .choice(.piru) {
            begin(.piru)
        }
    }

    /// The person tapped Connect: reads the address, asks the server whether it is a Piru
    /// server under that address, and only then changes anything.
    func connect() {
        guard !isWorking, !isBlocked else { return }
        problem = nil
        let choice: SyncServerChoice
        switch SyncServerChoice.parse(address) {
        case let .success(parsed): choice = parsed
        case let .failure(reason): return problem = .address(reason)
        }
        guard case let .own(host) = choice else { return pick(own: false) }
        address = host.name
        isWorking = true
        Task(name: "Check the server") {
            switch await SyncServerCheck.check(host) {
            case .success:
                isWorking = false
                begin(choice)
            case let .failure(failure):
                isWorking = false
                problem = .check(failure, host: host.name)
            }
        }
    }

    /// A change is one step from happening: the person confirms it, since the device leaves
    /// its journal. With the address lost there is no journal to leave and nothing to confirm.
    private func begin(_ choice: SyncServerChoice) {
        if kept == .lost {
            confirm(choice)
        } else {
            confirming = Pending(choice: choice)
        }
    }

    var isConfirming: Bool {
        get { confirming != nil }
        set {
            guard !newValue, confirming != nil else { return }
            confirming = nil
            picksOwn = kept != .choice(.piru)
        }
    }

    /// The person confirmed the change: App Lock's passcode comes first when it is on.
    func confirm(_ choice: SyncServerChoice) {
        confirming = nil
        if AppLockStore.shared.isEnabled {
            passcode = Pending(choice: choice)
        } else {
            change(to: choice)
        }
    }

    func passcodeConfirmed() {
        confirmed = passcode?.choice
    }

    /// The passcode sheet closed: the change it let through runs now, and a sheet closed
    /// without the passcode leaves the saved choice marked.
    func passcodeClosed() {
        if let confirmed {
            self.confirmed = nil
            change(to: confirmed)
        } else {
            picksOwn = kept != .choice(.piru)
        }
    }

    private func change(to choice: SyncServerChoice) {
        guard SyncServerView.isOffered(directory: .shared) else { return }
        isWorking = true
        Task(name: "Change the server") {
            do {
                try await SyncCoordinator.shared.changeServer(to: choice)
            } catch {
                problem = .notChanged
            }
            kept = SyncServerChoice.kept()
            picksOwn = kept != .choice(.piru)
            block = await SyncCoordinator.shared.serverChangeBlock()
            isWorking = false
        }
    }
}

// MARK: - Sections

private struct SyncServerChoiceSection: View {
    let model: SyncServerModel

    var body: some View {
        Section {
            SyncServerChoiceRow(title: Text(verbatim: "Piru"), isOn: !model.picksOwn) { model.pick(own: false) }
            SyncServerChoiceRow(title: Text("Your Own"), isOn: model.picksOwn) { model.pick(own: true) }
        } footer: {
            if model.kept == .lost {
                Text("This device's server address was lost. Enter it again, or choose Piru.")
                    .wrappingFooter()
            } else {
                Text("The server passes your journal between your devices and to the people you share with. Your journal is encrypted before it leaves this device, and no server can read it.")
                    .wrappingFooter()
            }
        }
        .disabled(model.isBlocked || model.isWorking)
        .listRowBackground(CardBackground())
    }
}

private struct SyncServerChoiceRow: View {
    let title: Text
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                title.foregroundStyle(.primary)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SyncServerAddressSection: View {
    @Bindable var model: SyncServerModel

    var body: some View {
        Section {
            TextField(text: $model.address, prompt: Text(verbatim: "relay.example.org")) {
                Text("Address")
            }
            .accessibilityLabel(Text("Address"))
            .accessibilityIdentifier("syncServer.address")
            .neverAutocapitalize()
            .autocorrectionDisabled()
            #if os(iOS)
                .keyboardType(.URL)
                .textContentType(.URL)
            #endif
                .submitLabel(.go)
                .onSubmit { model.connect() }
            Button {
                model.connect()
            } label: {
                if model.isWorking {
                    Label { Text("Checking…") } icon: { ProgressView() }
                } else {
                    Text("Connect")
                }
            }
            .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty || model.isSaved)
        } footer: {
            if let problem = model.problem {
                Text(problem.message).foregroundStyle(.red)
                    .wrappingFooter()
            } else if let host = model.connected {
                Text("Connected to \(host.name). On your own server, changes arrive when you open Piru. Your other devices need the same server.")
                    .wrappingFooter()
            } else {
                Text("The name of a server that runs Piru's relay, like relay.example.org.")
                    .wrappingFooter()
            }
        }
        .disabled(model.isBlocked || model.isWorking)
        .listRowBackground(CardBackground())
    }
}

private struct SyncServerBlockedSection: View {
    let block: SyncCoordinator.ServerChangeBlock

    var body: some View {
        Section {
            switch block {
            case .syncOn:
                Label {
                    Text("Turn off Journal Sync before changing the server. Your entries stay.")
                } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                NavigationLink {
                    YourDevicesView()
                } label: {
                    Text("Your Devices")
                }
            case let .people(names):
                Label {
                    Text("To change the server, stop sharing with \(names.formatted(.list(type: .and))) first. Sharing works between people on the same server.")
                } icon: {
                    Image(systemName: "person.2")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Wording

extension SyncServerModel {
    /// Whether the address in the field is the one saved: nothing to connect to again.
    var isSaved: Bool {
        guard let connected, case let .success(.own(typed)) = SyncServerChoice.parse(address) else { return false }
        return typed == connected
    }
}

extension SyncServerModel.Problem {
    var message: LocalizedStringKey {
        switch self {
        case .address(.ipAddress): "Use the server's name. Piru can't check the certificate of an IP address."
        case .address: "Enter the server's name, like relay.example.org."
        case let .check(.noAnswer, host): "No response from \(host). Check the address and verify the server is running."
        case let .check(.certificate, host): "\(host) has a certificate this device doesn't trust."
        case let .check(.notPiru, host): "\(host) is not a Piru server."
        case let .check(.tooOld, host): "The server at \(host) is too old for this version of Piru. Update it, then connect again."
        case let .check(.otherAddress, host): "The server at \(host) is set up under another address."
        case .notChanged: "The server wasn't changed. Try again."
        }
    }
}
