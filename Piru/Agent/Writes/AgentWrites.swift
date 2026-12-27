import Foundation
import SwiftData

/// What a committed write added to the journal.
nonisolated struct AgentWriteReceipt: Equatable, Sendable {
    let tool: AgentWriteTool
    /// The ids of the rows added, or of the stock item restocked.
    let entryIDs: [UUID]
    let summary: String
    /// The stock on hand after a restock.
    var newBalance: Double?
    var unit: String?
}

/// What every write tool returns.
nonisolated struct AgentWriteOutput: Codable, Equatable, Sendable {
    /// `logged`, `pending_confirmation` or `dry_run`.
    let status: String
    /// One line saying what was, or would be, written.
    let summary: String
    var proposalId: UUID?
    var expiresAt: Date?
    var entryIds: [UUID]?
    var doses: [AgentSimulateDose.DoseRow]?
    var interactions: AgentInteractionReport?
    var newBalance: Double?
    var unit: String?

    static let logged = "logged"
    static let pendingConfirmation = "pending_confirmation"
    static let dryRun = "dry_run"
}

/// The steps the three write tools share: the grant's guardrails, the choice
/// between a preview, a proposal and a commit, and the commit itself. A write
/// only ever adds a row; nothing here edits or deletes one.
@MainActor
enum AgentWrites {
    static let outputFields: [AgentSchema.Field] = [
        .required(
            "status", .oneOf([AgentWriteOutput.logged, AgentWriteOutput.pendingConfirmation, AgentWriteOutput.dryRun]),
            "logged: written. pending_confirmation: waiting for the person to approve in Piru; nothing is written yet. dry_run: checked, nothing written.",
        ),
        .required("summary", .anyString),
        .optional("proposalId", .anyString),
        .optional("expiresAt", .dateTime, "When an unapproved proposal lapses."),
        .optional("entryIds", .list(.anyString)),
        .optional("doses", .list(AgentSimulateDose.doseRowSchema)),
        .optional("interactions", AgentInteractionReport.schema, "Needs the active scope."),
        .optional("newBalance", .anyNumber),
        .optional("unit", .anyString),
    ]

    static let dryRunField = AgentSchema.Field.optional(
        "dryRun", .boolean, "Check the write and report what it would do, writing nothing. Default false.",
    )

    static func toolName(for tool: AgentWriteTool) -> String {
        switch tool {
        case .logDose: AgentLogDose.tool.name
        case .addSessionNote: AgentAddSessionNote.tool.name
        case .restockInventory: AgentRestockInventory.tool.name
        }
    }

    // MARK: Guardrails

    /// Refuse the write unless the grant's policy allows it at `time` for
    /// `substances`. `checksQuota` is false when a proposal is committed: it
    /// was counted when it was staged.
    static func check(
        _ tool: AgentWriteTool, call: AgentCall, time: Date, substances: [String] = [], asOf reference: Date? = nil,
        checksQuota: Bool = true,
    ) throws {
        guard call.grant.allowsWrite(tool), let policy = call.grant.writePolicy else { throw AgentError.writeDenied(tool) }
        let reference = reference ?? call.now
        if time > reference.addingTimeInterval(AgentWritePolicy.futureLimit) {
            throw AgentError(code: .writePolicyViolation, message: "The time is more than an hour ahead. This grant writes no further into the future.")
        }
        if time < reference.addingTimeInterval(-Double(policy.maxBackdateHours) * 3_600) {
            throw AgentError(
                code: .writePolicyViolation,
                message: "The time is more than \(policy.maxBackdateHours) hours back. This grant writes no further into the past.",
            )
        }
        if let allowed = policy.allowedSubstances {
            let identities = Set(allowed.map(identity)).union(allowed.map { "uid:" + $0 })
            if substances.contains(where: { !identities.contains(identity($0)) }) {
                throw AgentError(code: .writePolicyViolation, message: "This grant may not write that substance.")
            }
        }
        if checksQuota, call.writesUsed >= policy.maxWritesPerDay { throw quotaExceeded(policy.maxWritesPerDay) }
    }

    /// Thrown by a direct write's commit that only the person may decide:
    /// the write is held for approval, answering like any held write.
    /// Never thrown on approval, and never reaches an agent.
    nonisolated struct HeldForPerson: Error {}

    /// The refusal of a write past the grant's daily quota of `limit`.
    static func quotaExceeded(_ limit: Int) -> AgentError {
        AgentError(
            code: .writeQuotaExceeded,
            message: "This grant has used its \(limit) writes for the last 24 hours, proposals waiting for approval included.",
        )
    }

    /// What two names must share to be the same substance: the catalog's
    /// stable id, or its canonical name for a substance without one. A
    /// brand or a synonym resolves to its substance, as a logged name does.
    private static func identity(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let known = SubstanceLibrary.lookup(trimmed) else { return "name:" + trimmed.lowercased() }
        if let uid = known.substanceUID, !uid.isEmpty { return "uid:" + uid }
        return "name:" + known.name.lowercased()
    }

    // MARK: Outcome

    /// Finish a checked write: report it for a dry run, hold it for approval
    /// under stage-and-confirm, or commit it. `staysForApproval` holds it for
    /// the person whatever the grant's mode. `resolvedDoses` and
    /// `resolvedItem` are what a held write shows the person: the doses as
    /// they would be logged, the item a restock adds to.
    static func conclude(
        _ write: AgentProposedWrite, call: AgentCall, dryRun: Bool, summary: String,
        doses: [AgentSimulateDose.DoseRow]? = nil, interactions: AgentInteractionReport? = nil,
        shownInteractions: AgentInteractionReport? = nil, staysForApproval: Bool = false,
        resolvedDoses: [AgentResolvedDose] = [], resolvedItem: AgentResolvedItem? = nil,
    ) async throws -> AgentWriteOutput {
        if dryRun {
            return AgentWriteOutput(status: AgentWriteOutput.dryRun, summary: summary, doses: doses, interactions: shownInteractions)
        }
        let mode = staysForApproval && call.grant.writeMode == .direct ? AgentWriteMode.stageAndConfirm : call.grant.writeMode
        let held = { () throws -> AgentWriteOutput in
            guard let stage = call.stage else { throw AgentError.internalError }
            let action = stage(write, summary, AgentProposalShown(doses: resolvedDoses, item: resolvedItem, interactions: interactions))
            return AgentWriteOutput(
                status: AgentWriteOutput.pendingConfirmation, summary: summary, proposalId: action.id, expiresAt: action.expiresAt,
                doses: doses, interactions: shownInteractions,
            )
        }
        switch mode {
        case .disabled:
            throw AgentError.writeDenied(write.tool)
        case .stageAndConfirm:
            return try held()
        case .direct:
            let receipt: AgentWriteReceipt
            do {
                receipt = try await commit(write, call: call, proposedAt: call.now)
            } catch is HeldForPerson {
                return try held()
            }
            call.recordWrite(receipt.tool, entryIDs: receipt.entryIDs)
            return AgentWriteOutput(
                status: AgentWriteOutput.logged, summary: receipt.summary, entryIds: receipt.entryIDs, doses: doses,
                interactions: shownInteractions, newBalance: receipt.newBalance, unit: receipt.unit,
            )
        }
    }

    /// Write `write` into the journal: a direct write, or a proposal the
    /// person approved. The grant's time window is measured from
    /// `proposedAt`, so waiting for approval never pushes a write out of it.
    /// An approved proposal passes what the person was `shown`, and is
    /// refused (``AgentError/proposalChanged``) unless it commits exactly that.
    static func commit(
        _ write: AgentProposedWrite, call: AgentCall, proposedAt: Date, shown: AgentProposalShown? = nil,
    ) async throws -> AgentWriteReceipt {
        // The write lands in the journal the call was checked against, or nowhere.
        guard DoseIntentLogger.journalIsOpen(lock: call.environment.lock),
              let container = call.environment.writeJournal(), container === call.container,
              !call.environment.journalIsStandIn(container)
        else { throw AgentError.journalLocked }
        let context = container.mainContext
        switch write {
        case let .logDose(input):
            return try await AgentLogDose.commit(input, call: call, context: context, proposedAt: proposedAt, shown: shown)
        case let .addSessionNote(input):
            return try AgentAddSessionNote.commit(input, call: call, context: context, proposedAt: proposedAt)
        case let .restockInventory(input):
            return try AgentRestockInventory.commit(input, call: call, context: context, proposedAt: proposedAt, shown: shown?.item)
        }
    }

    /// ISO 8601, as the agent wrote and reads its times.
    static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
