import Foundation
import Observation

/// A write an agent asked for, exactly as it will be committed.
nonisolated enum AgentProposedWrite: Equatable, Sendable {
    case logDose(AgentLogDose.Input)
    case addSessionNote(AgentAddSessionNote.Input)
    case restockInventory(AgentRestockInventory.Input)

    var tool: AgentWriteTool {
        switch self {
        case .logDose: .logDose
        case .addSessionNote: .addSessionNote
        case .restockInventory: .restockInventory
        }
    }
}

/// A dose a grant proposed and the moment it proposed it, which a dose
/// proposed for "now" is logged at.
nonisolated struct AgentProposedDose: Equatable, Sendable {
    let input: AgentLogDose.Input
    let proposedAt: Date
}

/// A dose as a proposal would log it: the substance, unit and route staging
/// chose, the time, and the meal an oral dose keeps. What the person approves.
nonisolated struct AgentResolvedDose: Equatable, Sendable {
    let substance: String
    let productName: String?
    let saltForm: String?
    /// `nil` for a dose logged with its amount unknown.
    let amount: Double?
    let unit: String
    let route: RouteOfAdministration
    let time: Date
    let meal: MealState?
}

extension AgentResolvedDose {
    /// The dose `entry` would commit, read from an entry staged for a proposal.
    init(entry: DoseEntry) {
        self.init(
            substance: entry.substance, productName: entry.productName, saltForm: entry.saltForm,
            amount: entry.isUnknownDose ? nil : entry.amount, unit: entry.unit, route: entry.route,
            time: entry.timestamp, meal: entry.route == .oral ? entry.meal : nil,
        )
    }
}

/// The stock item a proposed restock adds to, as it was found when the
/// agent asked: the commit restocks this item and no other.
nonisolated struct AgentResolvedItem: Equatable, Sendable {
    let id: UUID
    /// The item's product name, or its substance.
    let name: String
    let unit: String
}

extension AgentResolvedItem {
    init(item: InventoryItem) {
        self.init(id: item.id, name: item.productName?.agentNonEmpty ?? item.substance, unit: item.unit)
    }
}

/// What the person is shown of a proposal, and so what its commit must
/// match: the doses as staged, the item a restock adds to, and what the
/// interaction rules said.
nonisolated struct AgentProposalShown: Equatable, Sendable {
    var doses: [AgentResolvedDose] = []
    var item: AgentResolvedItem?
    var interactions: AgentInteractionReport?
}

/// A write waiting for the person's yes. Nothing of it is in the journal.
nonisolated struct AgentPendingAction: Identifiable, Equatable, Sendable {
    let id: UUID
    let grantID: UUID
    let grantName: String
    /// The lens the grant was made in. The proposal is shown and approved
    /// in that lens alone.
    let grantLens: JournalLens
    /// The profile whose journal the write was proposed for.
    let journalID: UUID
    let createdAt: Date
    let expiresAt: Date
    let write: AgentProposedWrite
    /// One English line saying what would be written, as the agent was told.
    let summary: String
    /// What the interaction engine said of a proposed dose when it was staged.
    let interactions: AgentInteractionReport?
    /// The doses a proposed dose stages into, as they would be logged. Empty
    /// for any other write.
    var resolvedDoses: [AgentResolvedDose] = []
    /// The item a proposed restock adds to.
    var resolvedItem: AgentResolvedItem?

    /// What the person approves when they approve this.
    var shown: AgentProposalShown {
        AgentProposalShown(doses: resolvedDoses, item: resolvedItem, interactions: interactions)
    }
}

/// The writes waiting for approval. Held in memory alone: a proposal carries
/// the dose or the note text the agent proposed, lives 15 minutes, and is
/// worth nothing after a restart, so it never reaches the disk.
@MainActor
@Observable
final class AgentPendingActions {
    static let timeToLive: TimeInterval = 15 * 60

    private var actions: [AgentPendingAction] = []

    /// The proposals still alive at `now` that the journal on screen may
    /// show: made by a grant of `lens`, for journal `journalID`.
    func live(in lens: JournalLens, journalID: UUID, at now: Date) -> [AgentPendingAction] {
        actions.filter { $0.expiresAt > now && $0.grantLens == lens && $0.journalID == journalID }
    }

    /// How many proposals grant `id` has waiting at `now`. They count toward
    /// its daily quota, so staging cannot outrun it.
    func liveCount(for id: UUID, at now: Date) -> Int {
        actions.count { $0.grantID == id && $0.expiresAt > now }
    }

    /// The doses grant `id` has proposed for journal `journalID` and still
    /// waiting at `now`, for the interaction check a commit runs over what the
    /// person may yet approve. Proposals made for another journal (the decoy,
    /// or the real one while the decoy shows) never enter that check.
    func proposedDoses(of id: UUID, journalID: UUID, at now: Date) -> [AgentProposedDose] {
        actions.compactMap { action in
            guard action.grantID == id, action.journalID == journalID, action.expiresAt > now,
                  case let .logDose(input) = action.write else { return nil }
            return AgentProposedDose(input: input, proposedAt: action.createdAt)
        }
    }

    func stage(
        _ write: AgentProposedWrite, summary: String, shown: AgentProposalShown,
        grant: AgentGrant, lens: JournalLens, journalID: UUID, at now: Date,
    ) -> AgentPendingAction {
        actions.removeAll { $0.expiresAt <= now }
        let action = AgentPendingAction(
            id: UUID(), grantID: grant.id, grantName: grant.name, grantLens: lens, journalID: journalID,
            createdAt: now, expiresAt: now.addingTimeInterval(Self.timeToLive), write: write,
            summary: summary, interactions: shown.interactions, resolvedDoses: shown.doses, resolvedItem: shown.item,
        )
        actions.append(action)
        return action
    }

    /// Take proposal `id` out, or `nil` when it is gone or has expired at `now`.
    func take(_ id: UUID, at now: Date) -> AgentPendingAction? {
        guard let index = actions.firstIndex(where: { $0.id == id }) else { return nil }
        let action = actions.remove(at: index)
        return action.expiresAt > now ? action : nil
    }

    /// The proposal `id` without taking it, alive or not.
    func action(_ id: UUID) -> AgentPendingAction? {
        actions.first { $0.id == id }
    }

    /// Drop what grant `id` has waiting: the grant was revoked or removed.
    func discard(grant id: UUID) {
        actions.removeAll { $0.grantID == id }
    }

    /// Drop every proposal of a lens whose journal is gone.
    func discard(lens: JournalLens) {
        actions.removeAll { $0.grantLens == lens }
    }
}
