import SwiftUI

/// Brings a remote agent's sign-in to the person: Piru's journal window
/// forward with the sheet over it once Piru is unlocked. With no window
/// open, the menu bar's row opens one (``AgentMenuBarConnect``).
enum AgentConnectPresenter {
    static func raise() {
        guard MainWindow.bringForwardIfOpen() else { return }
        open()
    }

    static func open() {
        AppLockStore.shared.openWhenUnlocked {
            guard AppNavigator.shared.sheetStack.last != .agentConnect else { return }
            AppNavigator.shared.present(.agentConnect)
        }
    }
}

/// The menu bar popover's row for a sign-in waiting, which opens it in Piru.
/// It draws nothing while none waits.
struct AgentMenuBarConnect: View {
    @Environment(\.openWindow) private var openWindow
    @State private var host = AgentHost.shared

    var body: some View {
        if let count = host.oauth?.waiting.count, count > 0 {
            Button {
                MainWindow.bringForward(openWindow: openWindow)
                AgentConnectPresenter.open()
            } label: {
                Label {
                    Text("\(count) agent sign-ins waiting for you")
                } icon: {
                    Image(systemName: "person.badge.key")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("menuBar.agentConnect")
        }
    }
}

/// A remote agent's sign-in, waiting for the person's yes: who asks, where
/// the answer goes, and what it may read. Approving makes the grant; the
/// browser that started the sign-in moves on by itself.
struct AgentConnectSheet: View {
    @Environment(\.appNavigator) private var navigator
    @State private var host = AgentHost.shared

    var body: some View {
        Group {
            if let oauth = host.oauth, let consent = oauth.waiting.first {
                AgentConnectForm(consent: consent, remaining: oauth.waiting.count - 1) { draft in
                    oauth.answer(consent.id, with: draft)
                    if oauth.waiting.isEmpty { navigator.dismiss() }
                }
                .id(consent.id)
            } else {
                ContentUnavailableView {
                    Label("No Sign-In Waiting", systemImage: "person.badge.key")
                } description: {
                    Text("An agent's sign-in lasts ten minutes. Start it again from the agent.")
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { navigator.dismiss() }
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }
}

/// One sign-in's questions. The switches start from what the agent asked
/// for, private details off.
private struct AgentConnectForm: View {
    let consent: AgentRemoteConsent
    let remaining: Int
    let answer: (AgentGrantDraft?) -> Void

    @State private var name: String
    @State private var scopes: Set<AgentScope>
    @State private var lookbackDays: Int? = 30

    init(consent: AgentRemoteConsent, remaining: Int, answer: @escaping (AgentGrantDraft?) -> Void) {
        self.consent = consent
        self.remaining = remaining
        self.answer = answer
        _name = State(initialValue: consent.clientName)
        let asked = Set(consent.requestedScopes).subtracting(AgentScope.privateScopes)
        _scopes = State(initialValue: asked.isEmpty ? Set(AgentRemoteMetadata.defaultScopes) : asked)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Agent", value: consent.clientName)
                    LabeledContent("From", value: consent.clientHost)
                    LabeledContent("Answers Go To", value: consent.redirectHost)
                } header: {
                    Text("An Agent Wants to Connect")
                } footer: {
                    if consent.redirectIsLoopback {
                        Text("Its answer goes to an app on the computer that started the sign-in. Approve only if you started it yourself, just now.")
                    } else {
                        Text("Approve only if you started this sign-in yourself, just now, from \(consent.clientHost).")
                    }
                }

                Section("Name") {
                    TextField("Name", text: $name)
                }

                Section {
                    ForEach(AgentScope.journalScopes, id: \.self) { scope in
                        AgentScopeToggle(scope: scope, lookbackDays: lookbackDays, isOn: binding(scope))
                    }
                    AgentLookbackPicker(days: $lookbackDays)
                } header: {
                    Text("What It Reads")
                } footer: {
                    Text("It changes nothing in your journal. You can change what it reads, or remove it, in Settings ▸ AI & Agents.")
                }

                Section("Private Details") {
                    ForEach(AgentScope.privateScopes, id: \.self) { scope in
                        AgentScopeToggle(scope: scope, lookbackDays: lookbackDays, isOn: binding(scope))
                    }
                }

                if remaining > 0 {
                    Text("\(remaining) more sign-ins waiting after this one.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Connect \(consent.clientName)?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Decline") { answer(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Approve", action: approve)
                        .disabled(scopes.isEmpty || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func binding(_ scope: AgentScope) -> Binding<Bool> {
        Binding(
            get: { scopes.contains(scope) },
            set: { isOn in
                if isOn { scopes.insert(scope) } else { scopes.remove(scope) }
            },
        )
    }

    private func approve() {
        answer(AgentGrantDraft(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines), scopes: scopes, maxLookbackDays: lookbackDays,
        ))
    }
}
