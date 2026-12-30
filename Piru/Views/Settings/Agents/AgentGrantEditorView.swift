import SwiftUI

/// Add Agent and Edit Agent. A new agent is made by Add and its token shown
/// once at the top; an existing one saves each change as it is made.
struct AgentGrantEditorView: View {
    @State private var model: AgentGrantEditorModel
    @Environment(\.dismiss) private var dismiss

    init(model: AgentGrantEditorModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            Group {
                if let token = model.revealedToken {
                    AgentTokenSection(token: token)
                }
                AgentNameSection(name: $model.form.name)
                AgentReadsSection(form: $model.form)
                AgentWriteModeSection(mode: $model.form.writeMode)
                if model.form.writeMode != .disabled {
                    AgentWritePermissionsSection(form: $model.form)
                    AgentWriteLimitsSection(form: $model.form)
                }
                if case .editing = model.state {
                    AgentGrantManageSection(
                        name: model.form.name,
                        remoteClientHost: model.remoteClientHost,
                        replaceToken: model.replaceToken,
                        remove: removeAndLeave,
                    )
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle(model.state == .adding ? Text("Add Agent") : Text(verbatim: model.form.name))
        .inlineNavigationTitle()
        .toolbar {
            if model.state == .adding {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: model.create)
                        .disabled(!model.form.canSave)
                }
            } else if model.revealedToken != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.acknowledgeToken()
                        dismiss()
                    }
                }
            }
        }
        // The token is held only while this screen shows.
        .onDisappear { model.acknowledgeToken() }
    }

    private func removeAndLeave() {
        model.remove()
        dismiss()
    }
}

// MARK: - Token

/// The token, shown once: after the agent is made, or its token replaced.
private struct AgentTokenSection: View {
    let token: String

    @State private var copied = false

    var body: some View {
        Section {
            Text(verbatim: token)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .accessibilityIdentifier("agents.token")
            Button {
                PlatformPasteboard.copySecret(token)
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy Token", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        } header: {
            Text("Token")
        } footer: {
            Text("Piru keeps only a fingerprint of this token, so it won't be shown again. Give it to the agent now.")
                .wrappingFooter()
        }
        .onChange(of: token) { copied = false }
    }
}

// MARK: - Name

private struct AgentNameSection: View {
    @Binding var name: String

    var body: some View {
        Section {
            TextField("Name", text: $name, prompt: Text(verbatim: "Claude Code"))
                .neverAutocapitalize()
                .autocorrectionDisabled()
                .onChange(of: name) {
                    if name.count > AgentGrant.maximumNameLength {
                        name = String(name.prefix(AgentGrant.maximumNameLength))
                    }
                }
        } header: {
            Text("Name")
        }
    }
}

// MARK: - Reads

/// What the agent reads: the journal scopes, how far back, the private
/// details apart, and whether it answers while Piru is locked.
private struct AgentReadsSection: View {
    @Binding var form: AgentGrantForm

    var body: some View {
        Section {
            ForEach(AgentScope.journalScopes, id: \.self) { scope in
                AgentScopeToggle(
                    scope: scope, lookbackDays: form.lookbackDays,
                    isOn: Binding(get: { form.reads(scope) }, set: { form.setReads(scope, $0) }),
                )
            }
            AgentLookbackPicker(days: $form.lookbackDays)
        } header: {
            Text("What It Reads")
        } footer: {
            if form.inventoryFollowsRestock {
                Text("Stock & Routine is on because this agent may restock: it can't add to stock it can't read.")
                    .wrappingFooter()
            }
        }
        Section {
            ForEach(AgentScope.privateScopes, id: \.self) { scope in
                AgentScopeToggle(
                    scope: scope, lookbackDays: form.lookbackDays,
                    isOn: Binding(get: { form.reads(scope) }, set: { form.setReads(scope, $0) }),
                )
            }
            Toggle("Answer While Piru Is Locked", isOn: $form.allowWhileLocked)
        } header: {
            Text("Private Details")
        } footer: {
            Text("While Piru is locked, an agent allowed to answer can read but never change anything.")
                .wrappingFooter()
        }
    }
}

/// A scope as a switch with what it reads under it.
struct AgentScopeToggle: View {
    let scope: AgentScope
    let lookbackDays: Int?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(scope.title)
                    Group {
                        if scope == .history {
                            Text(verbatim: AgentScope.historyDetail(lookbackDays: lookbackDays))
                        } else {
                            Text(scope.detail)
                        }
                    }
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: scope.systemImage)
            }
        }
    }
}

/// How far back the journal may be read.
struct AgentLookbackPicker: View {
    @Binding var days: Int?

    var body: some View {
        Picker(selection: $days) {
            ForEach(AgentLookback.choices(including: days), id: \.self) { choice in
                Text(verbatim: AgentLookback.label(choice)).tag(choice)
            }
        } label: {
            Label("How Far Back", systemImage: "calendar")
        }
    }
}

// MARK: - Writes

private struct AgentWriteModeSection: View {
    @Binding var mode: AgentWriteMode

    var body: some View {
        Section {
            Picker(selection: $mode) {
                ForEach(AgentWriteMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                Label("Changes", systemImage: "square.and.pencil")
            }
        } header: {
            Text("What It Changes")
        } footer: {
            Text(mode.detail)
                .wrappingFooter()
        }
    }
}

/// Which changes the agent may make. It only ever adds: nothing it does edits
/// or deletes what is in the journal.
private struct AgentWritePermissionsSection: View {
    @Binding var form: AgentGrantForm

    var body: some View {
        Section {
            ForEach(AgentWriteTool.allCases, id: \.self) { tool in
                Toggle(isOn: Binding(get: { form.allows(tool) }, set: { form.setAllows(tool, $0) })) {
                    Label {
                        Text(tool.permissionTitle)
                    } icon: {
                        Image(systemName: tool.systemImage)
                    }
                }
            }
        } footer: {
            Text("An agent only adds to your journal. It can't edit or delete anything in it.")
                .wrappingFooter()
        }
    }
}

private struct AgentWriteLimitsSection: View {
    @Binding var form: AgentGrantForm

    var body: some View {
        Section {
            Stepper(
                value: $form.writesPerDay,
                in: AgentWritePolicy.writesPerDayRange,
            ) {
                LabeledContent {
                    Text(form.writesPerDay, format: .number)
                        .monospacedDigit()
                } label: {
                    Text("Changes a Day")
                }
            }
            Picker("How Far Back It Can Log", selection: $form.backdateHours) {
                ForEach(form.backdateChoices, id: \.self) { hours in
                    Text(Duration.seconds(hours * 3_600), format: .units(allowed: [.days, .hours], width: .wide))
                        .tag(hours)
                }
            }
            Toggle(isOn: $form.refusesDangerous) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Refuse Dangerous Combinations")
                    Text("A dose the interaction rules rank dangerous with what's active isn't written. When the agent can't see everything that may still be active, its doses wait for you instead.")
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("Limits")
        } footer: {
            Text("Changes waiting for your approval count toward the daily limit.")
                .wrappingFooter()
        }
    }
}

// MARK: - Manage

private struct AgentGrantManageSection: View {
    let name: String
    /// Set for an agent that signed in remotely: its tokens are its client's
    /// to renew, so the section offers removal alone.
    let remoteClientHost: String?
    let replaceToken: () -> Void
    let remove: () -> Void

    @State private var confirmingReplace = false
    @State private var confirmingRemove = false

    var body: some View {
        Section {
            if remoteClientHost == nil {
                Button("Replace Token") { confirmingReplace = true }
                    .confirmationDialog("Replace the Token?", isPresented: $confirmingReplace, titleVisibility: .visible) {
                        Button("Replace Token", action: replaceToken)
                    } message: {
                        Text("The current token stops working at once. You'll give the agent the new one.")
                    }
            }
            Button("Remove Agent", role: .destructive) { confirmingRemove = true }
                .confirmationDialog(
                    Text("Remove \(name)?"), isPresented: $confirmingRemove, titleVisibility: .visible,
                ) {
                    Button("Remove Agent", role: .destructive, action: remove)
                } message: {
                    Text("Its token stops working at once, and the changes it has waiting are dropped. Its past calls stay in the activity log.")
                }
        } footer: {
            if let remoteClientHost {
                Text("Signed in from \(remoteClientHost). Remove it to sign it out; it can sign in again only when you approve it in Piru.")
                    .wrappingFooter()
            }
        }
    }
}
