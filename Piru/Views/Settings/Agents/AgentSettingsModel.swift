import Foundation
import Observation

/// What Settings ▸ AI & Agents shows and changes: the grants, the pause
/// switch, the Shortcuts policy, the waiting changes and the activity log of
/// the journal lens on screen. While the decoy shows, that is the decoy's own
/// files, which hold nothing of the real journal's.
@MainActor
@Observable
final class AgentSettingsModel {
    /// A refused approval, said to the person.
    struct Refusal: Identifiable, Equatable {
        let id = UUID()
        let code: AgentErrorCode
    }

    @ObservationIgnored let enforcer: AgentPolicyEnforcer
    @ObservationIgnored private var approving: Set<UUID> = []
    /// The stores of the lens on screen; `nil` until ``refresh()``, and while
    /// this device's files cannot be read yet.
    private(set) var stores: AgentLensStores?
    /// The last approval that was refused, until the person dismisses it.
    private(set) var refusal: Refusal?

    /// Whether a refusal waits to be read; set to false when it was.
    var showsRefusal: Bool {
        get { refusal != nil }
        set { if !newValue { refusal = nil } }
    }

    init(enforcer: AgentPolicyEnforcer = .shared) {
        self.enforcer = enforcer
    }

    /// Find the stores of the lens on screen again: on appearing, and after
    /// the lens changed.
    func refresh() {
        stores = enforcer.showingStores
    }

    // MARK: Grants

    /// The lens's grants, oldest first.
    var grants: [AgentGrant] {
        stores?.grants.grants ?? []
    }

    func grant(_ id: UUID) -> AgentGrant? {
        stores?.grants.grants.first { $0.id == id }
    }

    /// The grants file is there and could not be read: every agent is paused
    /// until the person resets it.
    var isUnreadable: Bool {
        stores?.grants.isUnreadable ?? false
    }

    func resetUnreadable() {
        stores?.grants.resetUnreadable()
    }

    /// The person's pause switch, or the pause an unreadable file holds.
    var isPaused: Bool {
        stores?.grants.isPaused ?? false
    }

    func setPaused(_ paused: Bool) {
        stores?.grants.setPaused(paused)
    }

    // MARK: Shortcuts

    var shortcuts: AgentShortcutsPolicy {
        stores?.grants.shortcuts ?? AgentShortcutsPolicy()
    }

    func setShortcuts(_ policy: AgentShortcutsPolicy) {
        stores?.grants.setShortcuts(policy)
    }

    // MARK: Waiting changes

    /// The changes waiting for the person in the journal on screen, oldest first.
    var pendingActions: [AgentPendingAction] {
        enforcer.pendingActions.sorted { $0.createdAt < $1.createdAt }
    }

    /// Commit change `id`. A refusal is kept in ``refusal`` for the screen to say.
    func approve(_ id: UUID) async {
        // A second tap while the first commits would only be told the change is gone.
        guard approving.insert(id).inserted else { return }
        defer { approving.remove(id) }
        if case let .failure(error) = await enforcer.approve(id) {
            refusal = Refusal(code: error.code)
        }
    }

    func reject(_ id: UUID) {
        enforcer.reject(id)
    }

    // MARK: Activity

    /// The logged calls, newest first.
    var activity: [AgentAuditEntry] {
        Array((stores?.audit.entries ?? []).reversed())
    }
}

extension AgentSettingsModel.Refusal {
    /// Why the change was not made, in the person's words.
    var message: String {
        switch code {
        case .notFound:
            String(localized: "This change is gone: it expired, or the journal on screen changed since it was asked for.")
        case .journalLocked:
            String(localized: "Unlock Piru to approve changes.")
        case .scopeDenied, .unauthorized:
            String(localized: "This agent may no longer make this change.")
        case .writeQuotaExceeded:
            String(localized: "This agent has used all its changes for the last 24 hours.")
        case .writePolicyViolation:
            String(localized: "The time of this change is outside what this agent may write.")
        case .dangerousInteractionBlocked:
            String(localized: "The interaction rules rank this dose dangerous with what's active now, and this agent's settings refuse such a dose. You can log it yourself.")
        case .substanceUnknown:
            String(localized: "Piru doesn't know this substance.")
        case .unitIncompatible:
            String(localized: "The amount's unit doesn't fit this substance.")
        case .proposalChanged:
            String(localized: "This change would now save something different from what was shown. Ask the agent to propose it again.")
        default:
            String(localized: "Piru couldn't make this change.")
        }
    }
}
