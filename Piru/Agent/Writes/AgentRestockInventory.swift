import Foundation
import SwiftData

/// `piru_restock_inventory`: add to one tracked item's stock, through the
/// same refill as the Restock shortcut.
@MainActor
enum AgentRestockInventory {
    private enum Limits {
        static let nameLength = 120
        static let unitLength = 24
        static let amount = 0.000_001 ... 1_000_000.0
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var itemName: String
        var deltaAmount: Double
        var unit: String?
        var dryRun: Bool?
    }

    static let tool = AgentTool(
        "piru_restock_inventory",
        title: "Restock an item",
        description: """
        Add an amount to one tracked stock item, named as the inventory names it. Depending on the grant, \
        the refill is written at once or held until the person approves it in Piru. It only adds: stock is \
        never lowered or removed.
        """,
        scopes: [],
        writes: .restockInventory,
        input: [
            .required("itemName", .text(Limits.nameLength), "The item's product or substance name."),
            .required("deltaAmount", .number(Limits.amount), "How much to add, in the item's own unit."),
            .optional("unit", .text(Limits.unitLength), "Checked against the item's unit; a different unit is refused."),
            AgentWrites.dryRunField,
        ],
        output: AgentWrites.outputFields,
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> AgentWriteOutput {
        // The grant's tool, time and quota rules are checked before the stock
        // is looked at, so a refusal of them says nothing about what is kept.
        try AgentWrites.check(.restockInventory, call: call, time: call.now)
        let item = try item(for: input, call: call, context: call.context, at: call.now)
        return try await AgentWrites.conclude(
            .restockInventory(input), call: call, dryRun: input.dryRun ?? false,
            summary: summary(input, item: item, done: false, call: call),
        )
    }

    static func commit(_ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date) throws -> AgentWriteReceipt {
        try AgentWrites.check(.restockInventory, call: call, time: proposedAt, asOf: proposedAt, checksQuota: false)
        let item = try item(for: input, call: call, context: context, at: proposedAt)
        do {
            _ = try InventoryRestocker.restock(
                ids: [item.id], amount: input.deltaAmount, marksFull: false, in: context, lock: call.environment.lock,
            )
        } catch DoseIntentLogger.Failure.storeUnavailable {
            throw AgentError.journalLocked
        } catch {
            throw call.has(.inventory) ? AgentError.notFound("That item is no longer tracked.") : unmatched
        }
        let discloses = call.has(.inventory)
        return AgentWriteReceipt(
            tool: .restockInventory, entryIDs: [item.id], summary: summary(input, item: item, done: true, call: call),
            newBalance: discloses ? item.currentQuantity.agentValue : nil, unit: discloses ? item.unit : nil,
            showsEntryIDs: discloses,
        )
    }

    /// Every way a name can fail to pick out one item a grant without the
    /// inventory scope may restock: none, several, another unit, or a
    /// substance the grant may not write. One answer for all, so the refusal
    /// tells nothing of what is kept.
    private static let unmatched = AgentError.notFound(
        "No single tracked item this grant may restock has that name and unit.",
    )

    /// The one item of this journal's own stock that `input` names, under
    /// the grant's substance allowlist. A grant without the inventory scope
    /// gets ``unmatched`` for every failure.
    private static func item(for input: Input, call: AgentCall, context: ModelContext, at time: Date) throws -> InventoryItem {
        do {
            let item = try item(for: input, in: context)
            try AgentWrites.check(
                .restockInventory, call: call, time: time, substances: [item.substance], asOf: time, checksQuota: false,
            )
            return item
        } catch let error as AgentError where !call.has(.inventory) {
            throw error.code == .journalLocked ? error : unmatched
        }
    }

    /// The one item of this journal's own stock that `input` names.
    private static func item(for input: Input, in context: ModelContext) throws -> InventoryItem {
        let wanted = input.itemName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonical = SubstanceLibrary.lookup(wanted)?.name.lowercased()
        let matches = ((try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []).filter { item in
            let names = [item.productName, item.displayNameSnapshot, item.substance, SubstanceLibrary.lookup(item.substance)?.name]
                .compactMap { $0?.lowercased() }
            return names.contains(wanted) || canonical.map { names.contains($0) } == true
        }
        guard let item = matches.first else { throw AgentError.notFound("No tracked item has that name.") }
        guard matches.count == 1 else {
            throw AgentError.invalid("More than one tracked item has that name. Use the item's product name.")
        }
        if let unit = input.unit?.trimmingCharacters(in: .whitespaces), !unit.isEmpty,
           unit.caseInsensitiveCompare(item.unit) != .orderedSame {
            throw AgentError(code: .unitIncompatible, message: "That item is counted in another unit.")
        }
        return item
    }

    /// One line saying what is, or was, added. With the inventory scope it
    /// names the item as stored and its unit; without it, only what the
    /// agent wrote.
    private static func summary(_ input: Input, item: InventoryItem, done: Bool, call: AgentCall) -> String {
        let amount = input.deltaAmount.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
        let verb = done ? "Added" : "Add"
        guard call.has(.inventory) else {
            let unit = input.unit?.trimmingCharacters(in: .whitespaces).agentNonEmpty.map { " \($0)" } ?? ""
            return "\(verb) \(amount)\(unit) to \(input.itemName.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
        let name = item.productName?.agentNonEmpty ?? item.substance
        return "\(verb) \(amount) \(item.unit) to \(name)"
    }
}
