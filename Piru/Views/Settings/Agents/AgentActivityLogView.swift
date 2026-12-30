import SwiftUI

/// AI & Agents ▸ Activity: the calls the log keeps, newest first: when, who,
/// which tool, and what Piru answered. The log holds the names of a call's
/// arguments and never their values, so nothing of the journal shows here.
struct AgentActivityLogView: View {
    let model: AgentSettingsModel

    @State private var shown = Constants.page

    private enum Constants {
        /// Rows shown at first, and how many more each Show More adds.
        static let page = 100
    }

    var body: some View {
        let entries = model.activity
        List {
            Section {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "No Activity",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Calls from agents and shortcuts appear here."),
                    )
                } else {
                    ForEach(entries.prefix(shown)) { entry in
                        AgentActivityRow(entry: entry)
                    }
                    if entries.count > shown {
                        Button("Show More") { shown += Constants.page }
                    }
                }
            } footer: {
                if !entries.isEmpty {
                    Text("Piru keeps the last ^[\(AgentAuditLog.capacity) call](inflect: true), on this device alone.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Activity")
        .inlineNavigationTitle()
    }
}

private struct AgentActivityRow: View {
    let entry: AgentAuditEntry

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(verbatim: AgentActivityText.caller(of: entry))
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: Spacing.md)
                Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                    .captionSecondary()
                    .monospacedDigit()
            }
            Text(verbatim: entry.tool)
                .font(.caption.monospaced())
            Label {
                Text(verbatim: AgentActivityText.outcome(of: entry))
            } icon: {
                Image(systemName: entry.outcome == AgentAuditEntry.successOutcome ? "checkmark.circle" : "xmark.circle")
            }
            .captionSecondary()
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// How a log row names its caller and its outcome.
enum AgentActivityText {
    static func caller(of entry: AgentAuditEntry) -> String {
        if entry.grantID == AgentShortcutsPolicy.grantID { return String(localized: AgentShortcutsApp.name) }
        return entry.grantName ?? String(localized: "Unknown token")
    }

    static func outcome(of entry: AgentAuditEntry) -> String {
        if entry.outcome == AgentAuditEntry.successOutcome { return String(localized: "Answered") }
        guard let code = AgentErrorCode(rawValue: entry.outcome) else { return entry.outcome }
        if code == .unauthorized, entry.grantID == AgentShortcutsPolicy.grantID {
            return String(localized: "Refused: Shortcuts can't read your journal")
        }
        return switch code {
        case .unauthorized: String(localized: "Refused: token not accepted")
        case .scopeDenied: String(localized: "Refused: not allowed for this agent")
        case .journalLocked: String(localized: "Refused: Piru was locked")
        case .agentsPaused: String(localized: "Refused: agents paused")
        case .rateLimited: String(localized: "Refused: too many calls")
        case .writeQuotaExceeded: String(localized: "Refused: out of changes for today")
        case .writePolicyViolation: String(localized: "Refused: outside this agent's limits")
        case .dangerousInteractionBlocked: String(localized: "Refused: dangerous combination")
        case .proposalChanged: String(localized: "Refused: changed since it was shown")
        default: String(localized: "Failed: \(code.rawValue)")
        }
    }
}
