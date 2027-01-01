import SwiftUI
import UserNotifications

/// Tells the person a remote agent's sign-in waits, without taking the
/// screen: a request from the network never brings Piru forward. The menu
/// bar shows it (``AgentMenuBarConnect``), and a notification that names no
/// agent says so; the person opens the sheet from either.
enum AgentConnectPresenter {
    /// One identifier, so a second sign-in replaces the first notice.
    static let notificationIdentifier = "glass.kagerou.piru.agent-sign-in"

    static func raise() {
        let content = notificationContent()
        Task(name: "Notify of an agent sign-in") {
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: notificationIdentifier, content: content, trigger: nil),
            )
        }
    }

    /// The notice. It names no agent: who is asking is shown only once the
    /// person types the code its page shows.
    static func notificationContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "An Agent Is Signing In")
        content.body = String(localized: "Open it from Piru in the menu bar, then type the code its page shows.")
        content.threadIdentifier = notificationIdentifier
        return content
    }

    /// The sheet over Piru's window, once Piru is unlocked. Only ever from
    /// the person's own click.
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
        if let count = host.oauth?.waitingCount, count > 0 {
            Button {
                MainWindow.bringForward(openWindow: openWindow)
                AgentConnectPresenter.open()
            } label: {
                Label {
                    Text("^[\(count) agent](inflect: true) waiting to sign in")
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

/// A remote agent's sign-in, waiting for the person's yes. The sheet names
/// no sign-in until the person types the code its browser shows: anyone who
/// knows the tunnel's address can start one, and the code picks the one the
/// person started. Approving makes the grant; the browser moves on by itself.
struct AgentConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var host = AgentHost.shared
    /// The sign-in the typed code picked. It changes only when the person
    /// types a code or answers, never on its own.
    @State private var picked: AgentRemoteConsent?
    @State private var notice: LocalizedStringResource?

    var body: some View {
        Group {
            if let oauth = host.oauth, let picked {
                AgentConnectForm(consent: picked, remaining: max(oauth.waitingCount - 1, 0)) { draft in
                    answer(picked, with: draft, on: oauth)
                }
                .id(picked.id)
            } else if let oauth = host.oauth, oauth.waitingCount > 0 || oauth.lockedUntil != nil || oauth.isArmed(at: .now) {
                AgentCodeEntry(oauth: oauth, notice: notice) { consent in
                    notice = nil
                    picked = consent
                } decline: {
                    oauth.declineAll()
                    dismiss()
                }
            } else {
                ContentUnavailableView {
                    Label("No Sign-In Waiting", systemImage: "person.badge.key")
                } description: {
                    Text(notice ?? "An agent's sign-in lasts ten minutes. Start it again from the agent.")
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }

    private func answer(_ consent: AgentRemoteConsent, with draft: AgentGrantDraft?, on oauth: AgentOAuthServer) {
        picked = nil
        if let draft {
            notice = oauth.approve(consent.id, with: draft) ? nil : "That sign-in ended before you approved it. Start it again from the agent."
        } else {
            oauth.decline(consent.id)
        }
        if oauth.waitingCount == 0, notice == nil { dismiss() }
    }
}

/// The code field: Approve can't be reached until a typed code matches a
/// sign-in waiting. Decline, which needs no code, declines them all.
private struct AgentCodeEntry: View {
    let oauth: AgentOAuthServer
    let notice: LocalizedStringResource?
    let picked: (AgentRemoteConsent) -> Void
    let decline: () -> Void

    @State private var code = ""
    @State private var feedback: CodeFeedback?

    /// What the last whole code got. Drawn by `Text` itself, which applies
    /// the count's inflection; a `LocalizedStringResource` would show the markup.
    private enum CodeFeedback {
        case wrong(attemptsLeft: Int)
        case locked
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX"))
                        .font(.title2.monospaced())
                        .autocorrectionDisabled()
                        .onChange(of: code) { _, typed in check(typed) }
                } header: {
                    Text("Type the Code Your Browser Shows")
                } footer: {
                    switch (feedback, notice) {
                    case let (.wrong(attemptsLeft), _):
                        Text("That code matches no sign-in. ^[\(attemptsLeft) try](inflect: true) left.")
                            .wrappingFooter()
                    case (.locked, _):
                        Text("Too many wrong codes. Every waiting sign-in was declined; new ones can start in five minutes.")
                            .wrappingFooter()
                    case let (nil, notice?):
                        Text(notice)
                            .wrappingFooter()
                    case (nil, nil):
                        Text("An agent's sign-in page shows a code. Typing it here picks the sign-in you started; Piru shows nothing about one you didn't.")
                            .wrappingFooter()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Approve a Sign-In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Decline", action: decline)
                }
                // Never `.confirmationAction`: Return must never approve.
                ToolbarItem(placement: .primaryAction) {
                    Button("Approve") {}
                        .disabled(true)
                }
            }
        }
    }

    private func check(_ typed: String) {
        switch oauth.check(code: typed) {
        case .incomplete:
            break
        case let .matched(consent):
            picked(consent)
        case let .wrong(attemptsLeft):
            feedback = .wrong(attemptsLeft: attemptsLeft)
        case .locked:
            feedback = .locked
        }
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
                    LabeledContent("Signing In From", value: consent.clientHost)
                    LabeledContent("Answers Go To", value: consent.redirectHost)
                } header: {
                    Text("An Agent Wants to Connect")
                } footer: {
                    if consent.redirectIsLoopback {
                        Text("Its answer goes to an app on the computer that started the sign-in. Approve only if you started it yourself, just now.")
                            .wrappingFooter()
                    } else {
                        Text("Approve only if you started this sign-in yourself, just now, from \(consent.clientHost).")
                            .wrappingFooter()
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
                        .wrappingFooter()
                }

                Section("Private Details") {
                    ForEach(AgentScope.privateScopes, id: \.self) { scope in
                        AgentScopeToggle(scope: scope, lookbackDays: lookbackDays, isOn: binding(scope))
                    }
                }

                if remaining > 0 {
                    Text("^[\(remaining) more agent](inflect: true) waiting to sign in after this one.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Connect \(consent.clientName)?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Decline") { answer(nil) }
                }
                // Never `.confirmationAction`: Return must never approve.
                ToolbarItem(placement: .primaryAction) {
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
