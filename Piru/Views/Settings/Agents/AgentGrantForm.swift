import Foundation

/// What Add Agent and Edit Agent change: a grant's choices, kept inside the
/// rules the form must never let a person break.
///
/// - Restocking needs the inventory scope (the restock tool refuses without
///   it): allowing restock turns inventory on, and turning inventory off
///   takes restock away.
/// - The daily write quota and the backdate window stay inside
///   ``AgentWritePolicy``'s ranges.
///
/// The write policy is kept while writing is off, so switching writing back
/// on restores what was chosen; ``draft`` drops it for a grant that only reads.
nonisolated struct AgentGrantForm: Equatable, Sendable {
    var name: String
    private(set) var scopes: Set<AgentScope>
    var lookbackDays: Int?
    var writeMode: AgentWriteMode
    private(set) var policy: AgentWritePolicy
    var allowWhileLocked: Bool
    /// Kept as the grant had it: the form offers no expiry.
    var expiresAt: Date?

    /// Set when allowing restock turned inventory on, so the form can say why.
    private(set) var inventoryFollowsRestock = false

    /// The backdate windows the form offers, in hours.
    static let backdateChoices = [1, 6, 24, 72, 168]

    /// A new agent: substance info and what's active, 30 days back, no writes.
    static let newAgent = AgentGrantForm(AgentGrantDraft(name: "", scopes: [.reference, .active], maxLookbackDays: 30))

    init(_ draft: AgentGrantDraft) {
        name = draft.name
        scopes = draft.scopes
        lookbackDays = draft.maxLookbackDays
        writeMode = draft.writeMode
        policy = draft.writePolicy ?? AgentWritePolicy(allowedTools: [.logDose])
        allowWhileLocked = draft.allowWhileLocked
        expiresAt = draft.expiresAt
        // A grant read from a file that breaks the rule loses the write: the
        // form never widens what an agent reads on its own.
        if !scopes.contains(.inventory) { policy.allowedTools.remove(.restockInventory) }
    }

    init(grant: AgentGrant) {
        self.init(AgentGrantDraft(
            name: grant.name, scopes: grant.scopes, maxLookbackDays: grant.maxLookbackDays, writeMode: grant.writeMode,
            writePolicy: grant.writePolicy, allowWhileLocked: grant.allowWhileLocked, expiresAt: grant.expiresAt,
        ))
    }

    /// What the grant store is given.
    var draft: AgentGrantDraft {
        AgentGrantDraft(
            name: name, scopes: scopes, maxLookbackDays: lookbackDays, writeMode: writeMode,
            writePolicy: writeMode == .disabled ? nil : policy, allowWhileLocked: allowWhileLocked, expiresAt: expiresAt,
        ).normalized
    }

    /// A name with something in it.
    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Reads

    func reads(_ scope: AgentScope) -> Bool {
        scopes.contains(scope)
    }

    mutating func setReads(_ scope: AgentScope, _ on: Bool) {
        if on {
            scopes.insert(scope)
        } else {
            scopes.remove(scope)
            if scope == .inventory {
                policy.allowedTools.remove(.restockInventory)
                inventoryFollowsRestock = false
            }
        }
    }

    // MARK: Writes

    /// Whether the grant may make this change, with writing on.
    func allows(_ tool: AgentWriteTool) -> Bool {
        writeMode != .disabled && policy.allowedTools.contains(tool)
    }

    mutating func setAllows(_ tool: AgentWriteTool, _ on: Bool) {
        if on {
            policy.allowedTools.insert(tool)
            if tool == .restockInventory, !scopes.contains(.inventory) {
                scopes.insert(.inventory)
                inventoryFollowsRestock = true
            }
        } else {
            policy.allowedTools.remove(tool)
            if tool == .restockInventory { inventoryFollowsRestock = false }
        }
    }

    var writesPerDay: Int {
        get { policy.maxWritesPerDay }
        set {
            let range = AgentWritePolicy.writesPerDayRange
            policy.maxWritesPerDay = min(max(newValue, range.lowerBound), range.upperBound)
        }
    }

    var backdateHours: Int {
        get { policy.maxBackdateHours }
        set {
            let range = AgentWritePolicy.backdateHoursRange
            policy.maxBackdateHours = min(max(newValue, range.lowerBound), range.upperBound)
        }
    }

    /// Refuse, or hold for the person, a dose the interaction rules rank dangerous.
    var refusesDangerous: Bool {
        get { policy.requireDryRunCheck }
        set { policy.requireDryRunCheck = newValue }
    }

    /// The backdate windows to offer, with the grant's own among them.
    var backdateChoices: [Int] {
        Self.backdateChoices.contains(backdateHours) ? Self.backdateChoices : (Self.backdateChoices + [backdateHours]).sorted()
    }
}
