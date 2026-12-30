import SwiftUI

/// AI & Agents ▸ What Shortcuts Can Read: the scopes and lookback every
/// Shortcuts action on this device reads under.
struct AgentShortcutsView: View {
    let model: AgentSettingsModel

    var body: some View {
        let policy = model.shortcuts
        List {
            Group {
                Section {
                    ForEach(AgentScope.journalScopes, id: \.self) { scope in
                        AgentScopeToggle(scope: scope, lookbackDays: policy.maxLookbackDays, isOn: binding(for: scope, in: policy))
                    }
                    AgentLookbackPicker(days: Binding(
                        get: { policy.maxLookbackDays },
                        set: { days in update { $0.maxLookbackDays = days } },
                    ))
                }
                Section {
                    ForEach(AgentScope.privateScopes, id: \.self) { scope in
                        AgentScopeToggle(scope: scope, lookbackDays: policy.maxLookbackDays, isOn: binding(for: scope, in: policy))
                    }
                } header: {
                    Text("Private Details")
                } footer: {
                    Text("A shortcut can pass what it reads to any app or service it uses.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle(Text(AgentShortcutsApp.name))
        .inlineNavigationTitle()
    }

    private func binding(for scope: AgentScope, in policy: AgentShortcutsPolicy) -> Binding<Bool> {
        Binding(
            get: { policy.scopes.contains(scope) },
            set: { on in
                update {
                    if on { $0.scopes.insert(scope) } else { $0.scopes.remove(scope) }
                }
            },
        )
    }

    private func update(_ change: (inout AgentShortcutsPolicy) -> Void) {
        var policy = model.shortcuts
        change(&policy)
        model.setShortcuts(policy)
    }
}
