import SwiftUI

/// Devices & Backup ▸ Server ▸ Public Links: the share server that hosts a session's public web
/// links. It follows the sync server: Piru's relay goes with Piru's share server, and a relay
/// of the user's own goes with a share server only once one is named here.
struct ShareServerSection: View {
    /// The sync server saved on this device.
    let kept: SyncServerChoice.Kept

    var body: some View {
        switch kept {
        case .choice(.piru):
            Section {
                LabeledContent("Public Links") {
                    Text(verbatim: PublicShareServer.piru.name)
                }
            } footer: {
                Text("Public web links to your sessions are hosted here. Each is encrypted on your device, and the key stays in the link.")
            }
            .listRowBackground(CardBackground())
        case .choice(.own):
            ShareServerAddressSection()
        case .lost:
            EmptyView()
        }
    }
}

private struct ShareServerAddressSection: View {
    @State private var model = ShareServerModel()

    var body: some View {
        Section {
            TextField(text: $model.address, prompt: Text(verbatim: "shares.example.org")) {
                Text("Share Server")
            }
            .accessibilityLabel(Text("Share server address"))
            .neverAutocapitalize()
            .autocorrectionDisabled()
            #if os(iOS)
                .keyboardType(.URL)
                .textContentType(.URL)
            #endif
                .submitLabel(.done)
                .onSubmit { model.save() }
            Button {
                model.save()
            } label: {
                if model.isChecking {
                    Label { Text("Checking…") } icon: { ProgressView() }
                } else {
                    Text("Use This Server")
                }
            }
            .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty || model.isSaved || model.isChecking)
            if model.named != nil {
                Button("Stop Using a Share Server", role: .destructive) { model.forget() }
                    .disabled(model.isChecking)
            }
        } header: {
            Text("Public Links")
        } footer: {
            if let problem = model.problem {
                Text(problem.message).foregroundStyle(.red)
            } else if let named = model.named {
                Text("New public links are hosted at \(named.name). Links made before stay on their own server.")
            } else {
                Text("The server that hosts public web links, running piru-shares. Without one, a session goes out as an offline link that carries it whole.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Model

/// The share server named for a relay of the user's own: the typed address, and the check
/// that it answers as a share server before it is saved.
@Observable
final class ShareServerModel {
    var address: String
    private(set) var named: PublicShareServer?
    private(set) var isChecking = false
    private(set) var problem: Problem?

    enum Problem: Equatable {
        case address(SyncServerChoice.AddressProblem)
        case check(PublicLinkProblem)

        var message: LocalizedStringResource {
            switch self {
            case .address(.ipAddress): "Use the server's name. Piru can't check the certificate of an IP address."
            case .address: "Enter the server's name, like shares.example.org."
            case let .check(problem): problem.message
            }
        }
    }

    init() {
        let named = PublicShareHost.named()
        self.named = named
        address = named?.name ?? ""
    }

    /// Whether the address in the field is the one saved.
    var isSaved: Bool {
        guard let named, case let .success(typed) = PublicShareHost.parse(address) else { return false }
        return typed == named
    }

    /// Reads the address, asks it whether it is a share server, and names it only then.
    func save() {
        guard !isChecking, SyncServerView.isOffered(directory: .shared) else { return }
        problem = nil
        let server: PublicShareServer
        switch PublicShareHost.parse(address) {
        case let .success(parsed): server = parsed
        case let .failure(reason): return problem = .address(reason)
        }
        address = server.name
        isChecking = true
        Task(name: "Check the share server") {
            defer { isChecking = false }
            do {
                _ = try await PublicShareService.shared.check(server)
                PublicShareHost.save(server)
                named = server
            } catch {
                problem = PublicLinkProblem(error).map(Problem.check)
            }
        }
    }

    func forget() {
        guard SyncServerView.isOffered(directory: .shared) else { return }
        PublicShareHost.save(nil)
        named = nil
        address = ""
        problem = nil
    }
}
