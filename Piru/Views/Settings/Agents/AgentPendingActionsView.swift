import SwiftUI

/// The changes agents asked for and that wait for the person: what, which
/// agent, when, and what the interaction rules said of a dose, each with
/// Approve and Reject. Nothing of a waiting change is in the journal.
struct AgentPendingActionsView: View {
    let model: AgentSettingsModel

    private enum Constants {
        /// A waiting change lapses after 15 minutes; the list drops it within this.
        static let refresh: TimeInterval = 30
    }

    var body: some View {
        // Read again as the clock moves, so a lapsed change leaves the list.
        TimelineView(.periodic(from: .now, by: Constants.refresh)) { _ in
            let actions = model.pendingActions
            List {
                if actions.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "Nothing Waiting",
                            systemImage: "tray",
                            description: Text("When an agent that asks each time wants to change your journal, the change waits here."),
                        )
                    }
                    .listRowBackground(CardBackground())
                } else {
                    ForEach(actions) { action in
                        AgentPendingActionSection(
                            action: action,
                            approve: { Task(name: "Approve agent change") { await model.approve(action.id) } },
                            reject: { model.reject(action.id) },
                        )
                        .listRowBackground(CardBackground())
                    }
                }
            }
        }
        .themedPage()
        .navigationTitle("Waiting for Approval")
        .inlineNavigationTitle()
        .agentRefusalAlert(model)
    }
}

private extension View {
    /// Say why an approval was refused, until the person dismisses it.
    func agentRefusalAlert(_ model: AgentSettingsModel) -> some View {
        modifier(AgentRefusalAlert(model: model))
    }
}

private struct AgentRefusalAlert: ViewModifier {
    @Bindable var model: AgentSettingsModel

    func body(content: Content) -> some View {
        content.alert(
            "Not Approved",
            isPresented: $model.showsRefusal,
            presenting: model.refusal,
            actions: { _ in Button("OK") {} },
            message: { refusal in Text(refusal.message) },
        )
    }
}

/// One waiting change as a section: what it is, then Approve and Reject as
/// rows of their own, so each tap reaches its own control.
private struct AgentPendingActionSection: View {
    let action: AgentPendingAction
    let approve: () -> Void
    let reject: () -> Void

    var body: some View {
        Section {
            AgentPendingActionSummary(action: action)
            if let report = action.interactions, !report.classWarnings.isEmpty || !report.pkFindings.isEmpty {
                AgentPendingInteractions(report: report)
            }
            Button(action: approve) {
                Label("Approve", systemImage: "checkmark.circle")
            }
            .accessibilityIdentifier("agents.pending.approve")
            Button(role: .destructive, action: reject) {
                Label("Reject", systemImage: "xmark.circle")
            }
            .accessibilityIdentifier("agents.pending.reject")
        }
    }
}

/// What the change is, which agent asked, and when.
private struct AgentPendingActionSummary: View {
    let action: AgentPendingAction

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label {
                Text(action.write.tool.actionTitle)
                    .font(.headline)
            } icon: {
                Image(systemName: action.write.tool.systemImage)
            }
            ForEach(AgentPendingDescription.lines(of: action), id: \.self) { line in
                Text(verbatim: line)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(action.grantName) · \(action.createdAt.formatted(.relative(presentation: .named)))")
                .captionSecondary()
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// What the interaction rules said of a dose when the agent asked, worst
/// first, and any measured pharmacokinetic finding apart. Shown above
/// Approve, so a dose held because it ranks dangerous is read before it is
/// approved.
private struct AgentPendingInteractions: View {
    let report: AgentInteractionReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if report.hasDangerousWarning {
                Text("The interaction rules rank this dose dangerous with what you've logged.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(InteractionSeverity.dangerous.labelColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(report.classWarnings.enumerated()), id: \.offset) { _, warning in
                AgentPendingWarningRow(warning: warning)
            }
            ForEach(Array(report.pkFindings.enumerated()), id: \.offset) { _, finding in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: finding.pair)
                        .font(.subheadline)
                    if let effect = finding.labeledEffect ?? finding.mechanism {
                        Text(verbatim: effect)
                            .captionSecondary()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

private struct AgentPendingWarningRow: View {
    let warning: AgentInteractionReport.Warning

    var body: some View {
        let severity = InteractionSeverity(bundledName: warning.severity) ?? .caution
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(severity.color)
                    .accessibilityHidden(true)
                Text(severity.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(severity.labelColor)
                Text(verbatim: "\(warning.substanceA) + \(warning.substanceB)")
                    .font(.subheadline)
            }
            Text(verbatim: warning.description)
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The waiting changes as a sheet of their own: what the menu bar opens.
struct AgentApprovalsSheet: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    @State private var model = AgentSettingsModel()

    var body: some View {
        NavigationStack {
            AgentPendingActionsView(model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            navigator.dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(Text("Close"))
                    }
                }
        }
        .task(id: directory.lens) { model.refresh() }
    }
}
