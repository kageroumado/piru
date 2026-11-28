import AppIntents
import Foundation
import SwiftData
#if canImport(UIKit)
    import UIKit
#endif

/// A tracked inventory item as a Shortcuts value: the parameter Restock Doses
/// takes, and what both restock actions return, so a later step can read the
/// stock on hand or branch on Low on Stock.
nonisolated struct InventoryItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Inventory Item"
    static let defaultQuery = InventoryItemEntityQuery()

    /// The item's ``InventoryItem/id``, which Shortcuts stores and resolves on
    /// every run.
    let id: UUID

    @Property(title: "Name")
    var name: String

    @Property(title: "Amount on Hand")
    var quantity: Double

    @Property(title: "Unit")
    var unit: String

    /// At or below the item's low-stock level, or out. `false` for an item with
    /// no low-stock level.
    @Property(title: "Low on Stock")
    var isLow: Bool

    var displayRepresentation: DisplayRepresentation {
        let stock = "\(quantity.inventoryFormatted) \(unit)"
        let subtitle: LocalizedStringResource = isLow ? "\(stock) on hand, low" : "\(stock) on hand"
        return DisplayRepresentation(title: "\(name)", subtitle: subtitle)
    }

    @MainActor
    init(_ item: InventoryItem) {
        id = item.id
        name = item.displayTitle
        quantity = item.currentQuantity
        unit = item.unit
        isLow = item.stockStatus != .ok
    }
}

// MARK: - Query

/// Resolves ``InventoryItemEntity`` for Shortcuts: by identifier when a saved
/// shortcut runs, by name when a person types one, and every tracked item when
/// the picker opens.
nonisolated struct InventoryItemEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [InventoryItemEntity] {
        guard let context = DoseIntentLogger.modelContainer?.mainContext else { return [] }
        await SubstanceStore.shared.ensureAllLoaded()
        let wanted = Set(identifiers)
        return InventoryRestocker.trackedItems(in: context)
            .filter { wanted.contains($0.id) }
            .map { InventoryItemEntity($0) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [InventoryItemEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let context = DoseIntentLogger.modelContainer?.mainContext else { return [] }
        await SubstanceStore.shared.ensureAllLoaded()
        return InventoryRestocker.trackedItems(in: context)
            .filter {
                $0.displayTitle.localizedCaseInsensitiveContains(query)
                    || $0.substance.localizedCaseInsensitiveContains(query)
                    || $0.productName?.localizedCaseInsensitiveContains(query) == true
            }
            .map { InventoryItemEntity($0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [InventoryItemEntity] {
        // Nothing while the device is locked: what someone keeps in stock is
        // health data, and Siri shows suggestions on the lock screen.
        #if canImport(UIKit)
            guard UIApplication.shared.isProtectedDataAvailable else { return [] }
        #endif
        guard let context = DoseIntentLogger.modelContainer?.mainContext else { return [] }
        await SubstanceStore.shared.ensureAllLoaded()
        return InventoryRestocker.trackedItems(in: context).map { InventoryItemEntity($0) }
    }
}
