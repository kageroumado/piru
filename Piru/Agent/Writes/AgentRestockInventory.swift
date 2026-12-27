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
        // A refill answers with what is kept (the item's name, unit and new
        // balance), and whether a name matched at all says as much: the tool
        // is for a grant that reads the inventory.
        scopes: [.inventory],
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
        let item = try item(for: input, in: call.context)
        try AgentWrites.check(.restockInventory, call: call, time: call.now, substances: [item.substance])
        return try await AgentWrites.conclude(
            .restockInventory(input), call: call, dryRun: input.dryRun ?? false, summary: summary(input, item: item, done: false),
            resolvedItem: AgentResolvedItem(item: item),
        )
    }

    /// `shown` is the item an approved proposal was shown with: the commit
    /// restocks that item, and refuses when it is gone or no longer the same.
    static func commit(
        _ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date, shown: AgentResolvedItem? = nil,
    ) throws -> AgentWriteReceipt {
        let item = try shown.map { try self.item(matching: $0, in: context) } ?? item(for: input, in: context)
        try AgentWrites.check(
            .restockInventory, call: call, time: proposedAt, substances: [item.substance], asOf: proposedAt, checksQuota: false,
        )
        do {
            _ = try InventoryRestocker.restock(
                ids: [item.id], amount: input.deltaAmount, marksFull: false, in: context, lock: call.environment.lock,
            )
        } catch DoseIntentLogger.Failure.storeUnavailable {
            throw AgentError.journalLocked
        } catch {
            throw AgentError.notFound("That item is no longer tracked.")
        }
        return AgentWriteReceipt(
            tool: .restockInventory, entryIDs: [item.id], summary: summary(input, item: item, done: true),
            newBalance: item.currentQuantity.agentValue, unit: item.unit,
        )
    }

    /// The item a proposal was shown with, while it is still that item.
    private static func item(matching shown: AgentResolvedItem, in context: ModelContext) throws -> InventoryItem {
        let id = shown.id
        let found = try? context.fetch(FetchDescriptor<InventoryItem>(predicate: #Predicate { $0.id == id })).first
        guard let found, AgentResolvedItem(item: found) == shown else { throw AgentError.proposalChanged }
        return found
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

    private static func summary(_ input: Input, item: InventoryItem, done: Bool) -> String {
        let name = item.productName?.agentNonEmpty ?? item.substance
        let amount = input.deltaAmount.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
        return "\(done ? "Added" : "Add") \(amount) \(item.unit) to \(name)"
    }
}
