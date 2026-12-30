import SwiftUI

/// A screen AI & Agents pushes.
nonisolated enum AgentSettingsRoute: Hashable, Sendable {
    case add
    case edit(UUID)
    case pending
    case activity
    case shortcuts
}

/// Settings ▸ AI & Agents: who may read the journal on screen, what Shortcuts
/// may read, the changes waiting for the person, and what every caller did.
/// Agents connect through Piru for Mac, so the agents themselves are listed
/// there alone; every platform keeps Shortcuts and the activity log.
struct AgentSettingsView: View {
    @Environment(\.profileDirectory) private var directory
    @State private var model = AgentSettingsModel()

    var body: some View {
        List {
            Group {
                if model.isUnreadable {
                    AgentsUnreadableSection(reset: model.resetUnreadable)
                }
                AgentPendingSummarySection(count: model.pendingActions.count)
                #if os(macOS)
                    AgentPauseSection(isPaused: model.isPaused, isUnreadable: model.isUnreadable, setPaused: model.setPaused)
                    AgentHostSection()
                    AgentGrantListSection(grants: model.grants, isPaused: model.isPaused)
                #else
                    AgentConnectOnMacSection()
                #endif
                AgentShortcutsSummarySection(policy: model.shortcuts, setEnabled: setShortcutsEnabled)
                Section {
                    NavigationLink(value: AgentSettingsRoute.activity) {
                        Label("Activity", systemImage: "list.bullet.rectangle")
                    }
                } footer: {
                    Text("Every call an agent or a shortcut made, and what Piru answered. The log keeps no values: no substance, amount or note.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("AI & Agents")
        .largeNavigationTitle()
        .navigationDestination(for: AgentSettingsRoute.self) { route in
            AgentSettingsDestination(route: route, model: model)
        }
        // The lens decides whose grants show: while the decoy shows, the
        // decoy's own (empty) list.
        .task(id: directory.lens) { model.refresh() }
    }

    private func setShortcutsEnabled(_ enabled: Bool) {
        var policy = model.shortcuts
        policy.isEnabled = enabled
        model.setShortcuts(policy)
    }
}

/// The screens AI & Agents pushes, each made when pushed.
private struct AgentSettingsDestination: View {
    let route: AgentSettingsRoute
    let model: AgentSettingsModel

    var body: some View {
        switch route {
        case .add:
            if let stores = model.stores {
                AgentGrantEditorView(model: AgentGrantEditorModel(adding: stores, enforcer: model.enforcer))
            }
        case let .edit(id):
            if let stores = model.stores, let grant = model.grant(id) {
                AgentGrantEditorView(model: AgentGrantEditorModel(editing: grant, in: stores, enforcer: model.enforcer))
            }
        case .pending:
            AgentPendingActionsView(model: model)
        case .activity:
            AgentActivityLogView(model: model)
        case .shortcuts:
            AgentShortcutsView(model: model)
        }
    }
}

// MARK: - Sections

/// The grants file could not be read: every agent is paused until it is reset.
private struct AgentsUnreadableSection: View {
    let reset: () -> Void

    @State private var confirming = false

    var body: some View {
        Section {
            Label {
                Text("Piru couldn't read this device's agents file, so every agent is paused and Shortcuts can't read your journal.")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(InteractionSeverity.unsafe.labelColor)
            }
            Button("Reset Agents", role: .destructive) { confirming = true }
                .confirmationDialog("Reset Agents?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Reset Agents", role: .destructive, action: reset)
                } message: {
                    Text("Every agent is removed and its token stops working. Shortcuts go back to their defaults. Your journal is untouched.")
                }
        }
    }
}

/// How many changes wait for the person, above everything else when any do.
private struct AgentPendingSummarySection: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Section {
                NavigationLink(value: AgentSettingsRoute.pending) {
                    LabeledContent {
                        Text(count, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(Theme.accent)
                    } label: {
                        Label("Waiting for Approval", systemImage: "tray.full")
                    }
                }
                .accessibilityIdentifier("agents.pending")
            }
        }
    }
}

private struct AgentPauseSection: View {
    let isPaused: Bool
    let isUnreadable: Bool
    let setPaused: (Bool) -> Void

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { isPaused }, set: { setPaused($0) })) {
                Label("Pause All Agents", systemImage: "pause.circle")
            }
            .disabled(isUnreadable)
        } footer: {
            Text("While paused, every agent's call is refused. Shortcuts follow their own switch.")
                .wrappingFooter()
        }
    }
}

/// On iPhone and iPad: where agents connect.
private struct AgentConnectOnMacSection: View {
    var body: some View {
        Section {
            Label {
                Text("Agents such as Claude connect to Piru for Mac, which lists them and asks you before they change anything. Here, Shortcuts can read your journal.")
            } icon: {
                Image(systemName: "desktopcomputer")
            }
        }
    }
}

private struct AgentGrantListSection: View {
    let grants: [AgentGrant]
    let isPaused: Bool

    var body: some View {
        Section {
            ForEach(grants) { grant in
                NavigationLink(value: AgentSettingsRoute.edit(grant.id)) {
                    AgentGrantRow(grant: grant, isPaused: isPaused)
                }
            }
            NavigationLink(value: AgentSettingsRoute.add) {
                Label("Add Agent", systemImage: "plus")
            }
            .accessibilityIdentifier("agents.add")
        } header: {
            Text("Agents")
        } footer: {
            if grants.isEmpty {
                Text("An agent reads only what you allow it, and its token works on this Mac alone.")
                    .wrappingFooter()
            }
        }
    }
}

/// One agent: its name, what it reads, when it last called, whether it writes.
private struct AgentGrantRow: View {
    let grant: AgentGrant
    let isPaused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(verbatim: grant.name)
                    .font(.body.weight(.medium))
                Text(verbatim: AgentToken.scheme + grant.tokenPrefix + "…")
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
            }
            Text(verbatim: AgentScope.summary(of: grant.scopes))
                .captionSecondary()
            TimelineView(.everyMinute) { context in
                Text(verbatim: status(at: context.date))
                    .captionSecondary()
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private func status(at now: Date) -> String {
        let writes = String(localized: grant.writeMode.title)
        if grant.revokedAt != nil { return String(localized: "Revoked") }
        if !grant.isLive(at: now) { return String(localized: "Expired") }
        let used = grant.lastUsedAt.map {
            String(localized: "Last used \($0.formatted(.relative(presentation: .named)))")
        } ?? String(localized: "Never used")
        let parts = isPaused ? [String(localized: "Paused"), writes] : [used, writes]
        return parts.joined(separator: " · ")
    }
}

/// Whether Shortcuts may read, and a way into what they may read.
private struct AgentShortcutsSummarySection: View {
    let policy: AgentShortcutsPolicy
    let setEnabled: (Bool) -> Void

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { policy.isEnabled }, set: { setEnabled($0) })) {
                Label("Shortcuts Can Read Your Journal", systemImage: "square.2.layers.3d")
            }
            if policy.isEnabled {
                NavigationLink(value: AgentSettingsRoute.shortcuts) {
                    LabeledContent {
                        Text(verbatim: AgentLookback.label(policy.maxLookbackDays))
                    } label: {
                        Text("What Shortcuts Can Read")
                    }
                }
            }
        } header: {
            Text(AgentShortcutsApp.name)
        } footer: {
            Text("Piru's Shortcuts actions, such as Get Piru Brief, read only what you allow here. Logging a dose from a shortcut is not affected.")
                .wrappingFooter()
        }
    }
}
