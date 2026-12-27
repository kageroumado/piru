import AppIntents
import Foundation
import SwiftData
import WidgetKit

/// "Restock Inventory": adds stock to the tracked items a shortcut names, with no
/// screen — a tap on an NFC tag when a refill is picked up. Each item takes
/// the given amount in its own unit, or repeats its last refill. Returns the
/// items as they stand after the restock.
struct RestockInventoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Restock Inventory"
    static let description = IntentDescription(
        "Adds stock to tracked items without opening Piru, and returns each item's new amount on hand.",
        categoryName: "Inventory",
    )
    // Never `.alwaysAllowed`: what someone keeps in stock is health data, and
    // this must not run from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Items")
    var items: [InventoryItemEntity]

    @Parameter(title: "Amount", description: "Added to each item, in the item's own unit. Leave empty to repeat each item's last refill.")
    var amount: Double?

    @Parameter(title: "Mark as Full Supply", description: "Sets the new total as a full supply on the supply bar.", default: false)
    var marksFull: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Restock \(\.$items) by \(\.$amount)") {
            \.$marksFull
        }
    }

    // `perform` is nonisolated by inference, and the write and its summary read
    // main-actor state; the framework hops here for an async witness.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[InventoryItemEntity]> & ProvidesDialog {
        await SubstanceStore.shared.ensureAllLoaded()
        guard let container = DoseIntentLogger.ownJournal() else { throw DoseIntentLogger.Failure.storeUnavailable }
        let report = try InventoryRestocker.restock(
            ids: items.map(\.id), amount: amount, marksFull: marksFull, in: container.mainContext,
        )
        return .result(
            value: report.restocked.map { InventoryItemEntity($0) },
            dialog: IntentDialog(LocalizedStringResource(stringLiteral: report.dialog)),
        )
    }
}

/// "Restock All Inventory": repeats every tracked item's last refill, with no
/// screen — the shortcut to run after a pharmacy trip. An item with no earlier
/// refill is left as it is and named in the dialog.
struct RestockAllInventoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Restock All Inventory"
    static let description = IntentDescription(
        "Repeats each tracked item's last refill without opening Piru, and returns each item's new amount on hand.",
        categoryName: "Inventory",
    )
    // Never `.alwaysAllowed`: what someone keeps in stock is health data, and
    // this must not run from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Mark as Full Supply", description: "Sets the new totals as a full supply on the supply bar.", default: false)
    var marksFull: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Restock every tracked item") {
            \.$marksFull
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[InventoryItemEntity]> & ProvidesDialog {
        await SubstanceStore.shared.ensureAllLoaded()
        guard let container = DoseIntentLogger.ownJournal() else { throw DoseIntentLogger.Failure.storeUnavailable }
        let report = try InventoryRestocker.restockAll(marksFull: marksFull, in: container.mainContext)
        return .result(
            value: report.restocked.map { InventoryItemEntity($0) },
            dialog: IntentDialog(LocalizedStringResource(stringLiteral: report.dialog)),
        )
    }
}

// MARK: - Restocker

/// The headless restock behind both actions: the restock form's commit with no
/// form on screen. Every write goes through ``InventoryService/restock`` under
/// ``SharedInventory/write(to:directory:_:)``, as the form's does, so a
/// shared-in item restocks in its owner's store and a crossed threshold alerts
/// its owner. The catalog must be loaded (item titles resolve through it).
@MainActor
enum InventoryRestocker {
    /// What a restock did: the items it restocked, as they now stand, and the
    /// items it left alone for want of an earlier refill to repeat.
    struct Report {
        let restocked: [InventoryItem]
        let skipped: [InventoryItem]

        /// One line per restocked item, "Sertraline: 42 tabs on hand", with
        /// ", still low" when the restock left it at or below its low-stock
        /// level; then the skipped items.
        var dialog: String {
            var lines: [String] = restocked.map { item -> String in
                let stock = "\(item.currentQuantity.inventoryFormatted) \(item.unit.unitDisplay(for: item.currentQuantity))"
                return item.stockStatus == .ok
                    ? String(localized: "\(item.displayTitle): \(stock) on hand")
                    : String(localized: "\(item.displayTitle): \(stock) on hand, still low")
            }
            if !skipped.isEmpty {
                let names = skipped.map(\.displayTitle).formatted(.list(type: .and))
                lines.append(String(localized: "Skipped \(names): no earlier refill to repeat."))
            }
            return lines.joined(separator: "\n")
        }
    }

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case nothingTracked
        case itemsGone
        case amountNotPositive
        case needsAmount(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .nothingTracked: "Piru is not tracking any stock yet."
            case .itemsGone: "Piru no longer tracks these items."
            case .amountNotPositive: "Enter an amount above zero."
            case let .needsAmount(name): "Enter an amount for \(name): it has no earlier refill to repeat."
            }
        }
    }

    /// The items the inventory list shows for the journal `context` reads
    /// (``DoseIntentLogger/readableJournal(directory:)``): its own, then those
    /// other profiles share with it, in the list's manual order and then by
    /// name. While a linked profile shows that is the owner's journal. None
    /// while the device or Piru is locked
    /// (``DoseIntentLogger/journalIsOpen(lock:)``): what someone keeps in
    /// stock is health data. Every entity query reads through here.
    static func trackedItems(
        in context: ModelContext, lock: AppLockStore = .shared, directory: ProfileDirectory = .shared,
    ) -> [InventoryItem] {
        guard DoseIntentLogger.journalIsOpen(lock: lock) else { return [] }
        let own = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
        let journal = directory.showsLinkedProfile ? directory.owner.id : directory.activeProfileID
        let titled = (own + SharedInventory.shared.inboundItems(for: journal)).map { (item: $0, title: $0.displayTitle) }
        return titled.sorted { lhs, rhs in
            lhs.item.sortOrder != rhs.item.sortOrder
                ? lhs.item.sortOrder < rhs.item.sortOrder
                : lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }.map(\.item)
    }

    /// Restock the tracked items `ids` names: `amount` each, in each item's
    /// unit, or each item's last refill when `amount` is `nil`. Nothing is
    /// written unless every item has an amount, and nothing while the device
    /// or Piru is locked.
    static func restock(
        ids: [UUID], amount: Double?, marksFull: Bool, in context: ModelContext, lock: AppLockStore = .shared,
    ) throws -> Report {
        guard DoseIntentLogger.journalIsOpen(lock: lock) else { throw DoseIntentLogger.Failure.storeUnavailable }
        if let amount, amount <= 0 { throw Failure.amountNotPositive }
        let wanted = Set(ids)
        let items = trackedItems(in: context, lock: lock).filter { wanted.contains($0.id) }
        guard !items.isEmpty else { throw Failure.itemsGone }
        var plan: [(item: InventoryItem, amount: Double)] = []
        for item in items {
            guard let added = amount ?? InventoryMath.lastRefill(of: item) else {
                throw Failure.needsAmount(item.displayTitle)
            }
            plan.append((item, added))
        }
        return try apply(plan, skipped: [], marksFull: marksFull, in: context)
    }

    /// Repeat every tracked item's last refill; an item with none is skipped.
    /// Nothing is written while the device or Piru is locked.
    static func restockAll(marksFull: Bool, in context: ModelContext, lock: AppLockStore = .shared) throws -> Report {
        guard DoseIntentLogger.journalIsOpen(lock: lock) else { throw DoseIntentLogger.Failure.storeUnavailable }
        let items = trackedItems(in: context, lock: lock)
        guard !items.isEmpty else { throw Failure.nothingTracked }
        var plan: [(item: InventoryItem, amount: Double)] = []
        var skipped: [InventoryItem] = []
        for item in items {
            if let refill = InventoryMath.lastRefill(of: item) {
                plan.append((item, refill))
            } else {
                skipped.append(item)
            }
        }
        return try apply(plan, skipped: skipped, marksFull: marksFull, in: context)
    }

    private static func apply(
        _ plan: [(item: InventoryItem, amount: Double)],
        skipped: [InventoryItem],
        marksFull: Bool,
        in context: ModelContext,
    ) throws -> Report {
        for (item, amount) in plan {
            SharedInventory.write(to: item) {
                InventoryService.restock(
                    item, amount: amount, note: nil, setBaseline: marksFull, in: item.modelContext ?? context,
                )
            }
        }
        try context.save()
        if !plan.isEmpty { WidgetCenter.shared.reloadAllTimelines() }
        return Report(restocked: plan.map(\.item), skipped: skipped)
    }
}
